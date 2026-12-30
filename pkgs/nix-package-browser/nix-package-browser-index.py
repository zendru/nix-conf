#!/usr/bin/env python3
"""Gera o índice do buscador de pacotes (nixpkgs + chaotic + flakes)."""

import argparse
import datetime
import hashlib
import json
import os
import subprocess
import sys
import tempfile

NIX = os.environ.get("NIX_BIN", "/run/current-system/sw/bin/nix")
DEFAULT_REPO = os.environ.get("NIX_PACKAGE_BROWSER_REPO", "/home/Yuhw/nix-conf")
SYSTEM = os.environ.get("NIX_PACKAGE_BROWSER_SYSTEM", "x86_64-linux")


def progress(msg: str) -> None:
    print(msg, file=sys.stderr, flush=True)


def run_nix(args, repo: str):
    proc = subprocess.run(
        [NIX] + args,
        cwd=repo,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=900,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"nix {' '.join(args[:3])} falhou (rc={proc.returncode}):\n"
            + (proc.stderr or proc.stdout or "")[-4000:]
        )
    return proc.stdout


def flake_fingerprint(repo: str) -> str:
    with open(os.path.join(repo, "flake.lock"), "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def load_lock(repo: str):
    with open(os.path.join(repo, "flake.lock"), "r", encoding="utf-8") as f:
        return json.load(f)


def resolve_input_paths(repo: str):
    expr = (
        "builtins.mapAttrs (n: v: v.outPath) "
        f"(builtins.getFlake {json.dumps('path:' + repo)}).inputs"
    )
    out = run_nix(["eval", "--impure", "--json", "--expr", expr], repo)
    return json.loads(out)


def github_ref(locked: dict) -> str:
    if locked.get("type") == "github" and locked.get("rev"):
        return f"github:{locked['owner']}/{locked['repo']}/{locked['rev']}"
    if locked.get("type") == "github":
        return f"github:{locked['owner']}/{locked['repo']}"
    if locked.get("type") == "tarball":
        return locked.get("url", "")
    return locked.get("url", "")


def root_inputs(lock: dict):
    nodes = lock.get("nodes", {})
    root = nodes.get("root", {}).get("inputs", {})
    out = {}
    for name, target in root.items():
        node_name = target if isinstance(target, str) else name
        node = nodes.get(node_name, {})
        out[name] = (node.get("locked", {}), node.get("original", {}))
    return out


def nixpkgs_entries(path: str, repo: str):
    progress("Indexando nixpkgs unstable (nix search)...")
    raw = run_nix(["search", f"path:{path}", "^", "--json"], repo)
    data = json.loads(raw)
    prefix = f"legacyPackages.{SYSTEM}."
    entries = []
    for key, meta in data.items():
        if not isinstance(meta, dict):
            continue
        attr = key[len(prefix):] if key.startswith(prefix) else key
        entries.append(
            {
                "source": "nixpkgs",
                "attr": attr,
                "pname": meta.get("pname") or attr.split(".")[-1],
                "version": meta.get("version") or "",
                "description": meta.get("description") or "",
            }
        )
    progress(f"nixpkgs: {len(entries)} pacotes.")
    return entries


def eval_flake_packages(flake: str, system: str, repo: str):
    expr = f"""
let
  f = builtins.getFlake {json.dumps(flake)};
  ps = f.packages.{system} or {{}};
  metaOf = v:
    let
      res = builtins.tryEval (if builtins.isAttrs v && (v ? meta) then v.meta else {{}});
      m = if res.success && builtins.isAttrs res.value then res.value else {{}};
      s = x: if builtins.isString x then x else "";
      h = m.homepage or "";
      homepage =
        if builtins.isString h then h
        else if builtins.isList h && h != [] && builtins.isString (builtins.head h) then builtins.head h
        else "";
    in {{
      pname = s (v.pname or m.pname or "");
      version = s (v.version or m.version or "");
      description = s (m.description or "");
      homepage = homepage;
    }};
in builtins.mapAttrs (name: v: (metaOf v) // {{ attr = name; }}) ps
"""
    out = run_nix(["eval", "--impure", "--json", "--expr", expr], repo)
    data = json.loads(out)
    entries = []
    for name, meta in data.items():
        if not isinstance(meta, dict):
            continue
        pname = meta.get("pname") or name
        entries.append(
            {
                "attr": meta.get("attr") or name,
                "pname": pname or name,
                "version": meta.get("version") or "",
                "description": meta.get("description") or "",
                "homepage": meta.get("homepage") or "",
            }
        )
    return entries


def flake_entries(source_id: str, flake_path: str, label: str, repo: str):
    progress(f"Indexando {label}...")
    flake_ref = f"path:{flake_path}"
    raw = eval_flake_packages(flake_ref, SYSTEM, repo)
    entries = []
    for item in raw:
        attr = item.pop("attr")
        item["source"] = source_id
        item["attr"] = attr
        entries.append(item)
    progress(f"{label}: {len(entries)} pacotes.")
    return entries


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", default=DEFAULT_REPO)
    ap.add_argument("--output", default=os.path.expanduser("~/.cache/nix-package-browser/index.json"))
    args = ap.parse_args()

    repo = os.path.abspath(args.repo)
    output = os.path.abspath(args.output)
    os.makedirs(os.path.dirname(output), exist_ok=True)

    fingerprint = flake_fingerprint(repo)
    lock = load_lock(repo)
    inputs = resolve_input_paths(repo)
    inputs_lock = root_inputs(lock)

    sources = {}
    jobs = []

    if "nixpkgs" in inputs:
        rev = inputs_lock.get("nixpkgs", ({}, {}))[0].get("rev", "")
        sources["nixpkgs"] = {
            "label": "nixpkgs unstable",
            "kind": "nixpkgs",
            "rev": rev,
            "command_ref": "nixpkgs",
        }
        jobs.append(("nixpkgs", "nixpkgs unstable", inputs["nixpkgs"]))

    if "chaotic" in inputs:
        locked = inputs_lock.get("chaotic", ({}, {}))[0]
        rev = locked.get("rev", "")
        ref = github_ref(locked) if locked else "github:chaotic-cx/nyx/nyxpkgs-unstable"
        sources["chaotic"] = {
            "label": "chaotic (Nyx)",
            "kind": "chaotic",
            "rev": rev,
            "command_ref": ref,
            "homepage": "https://github.com/chaotic-cx/nyx",
        }
        jobs.append(("chaotic", "chaotic (Nyx)", inputs["chaotic"]))

    for name, path in sorted(inputs.items()):
        if name in ("nixpkgs", "chaotic"):
            continue
        locked = inputs_lock.get(name, ({}, {}))[0]
        ref = github_ref(locked) if locked else f"path:{path}"
        if not ref:
            ref = f"path:{path}"
        source_id = f"flake:{name}"
        sources[source_id] = {
            "label": f"flake {name}",
            "kind": "flake",
            "rev": locked.get("rev", ""),
            "command_ref": ref,
        }
        jobs.append((source_id, f"flake {name}", path))

    # Pacotes do próprio flake nix-conf (quando existirem).
    warnings = []
    try:
        local_entries = flake_entries("nix-conf", repo, "nix-conf (local flake)", repo)
        if local_entries:
            sources["nix-conf"] = {
                "label": "flake nix-conf (local)",
                "kind": "local",
                "rev": "",
                "command_ref": f"path:{repo}",
            }
            local_entries_result = local_entries
        else:
            local_entries_result = []
    except Exception as exc:  # noqa: BLE001
        warnings.append("nix-conf")
        progress(f"nix-conf local sem packages indexáveis: {str(exc).splitlines()[0]}")
        local_entries_result = []

    # Alguns flakes sem packages falham; ignora individualmente.
    all_entries = []
    for source_id, label, path in jobs:
        try:
            if source_id == "nixpkgs":
                entries = nixpkgs_entries(path, repo)
                if not entries:
                    raise RuntimeError("nixpkgs retornou um índice vazio")
            else:
                entries = flake_entries(source_id, path, label, repo)
            if not entries:
                sources.pop(source_id, None)
                continue
            all_entries.extend(entries)
            sources[source_id]["count"] = len(entries)
        except Exception as exc:  # noqa: BLE001
            if source_id == "nixpkgs":
                raise
            warnings.append(label)
            progress(f"Aviso: não indexou {label}: {str(exc).splitlines()[0]}")
            sources.pop(source_id, None)
    if local_entries_result:
        all_entries.extend(local_entries_result)
        sources["nix-conf"]["count"] = len(local_entries_result)

    if not all_entries or fingerprint != flake_fingerprint(repo):
        raise RuntimeError("Índice vazio ou flake.lock alterado durante a busca. Tente novamente.")
    index = {
        "fingerprint": fingerprint,
        "warnings": warnings,
        "generated_at": datetime.datetime.now().isoformat(timespec="seconds"),
        "repo": repo,
        "system": SYSTEM,
        "sources": sources,
        "entries": all_entries,
    }

    tmp_fd, tmp_path = tempfile.mkstemp(prefix=".index-", suffix=".json", dir=os.path.dirname(output))
    try:
        with os.fdopen(tmp_fd, "w", encoding="utf-8") as f:
            json.dump(index, f, ensure_ascii=False, separators=(",", ":"))
        os.replace(tmp_path, output)
    finally:
        if os.path.exists(tmp_path):
            os.unlink(tmp_path)

    progress(f"Índice pronto: {len(all_entries)} pacotes ({len(sources)} fontes).")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:  # noqa: BLE001
        progress(f"ERRO: {exc}")
        sys.exit(1)
