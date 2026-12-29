#!@PYTHON@
"""Compartilha arquivos do Google Drive montado e revoga links após 1 dia.

O Google Drive não permite definir expirationTime em permissões do tipo
"anyone" (link público), então o link é criado pelo rclone e a permissão
pública é removida pelo timer local `google-drive-unshare` após 24 h.
"""

import configparser
import fcntl
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

RCLONE = "@RCLONE@"
WL_COPY = "@WL_COPY@"
NOTIFY_SEND = "@NOTIFY_SEND@"

HOME = os.environ.get("HOME") or os.path.expanduser("~")
MOUNT_DIR = os.path.realpath(os.path.join(HOME, "GoogleDrive"))
CONFIG_PATH = os.path.join(
    os.environ.get("XDG_CONFIG_HOME", os.path.join(HOME, ".config")),
    "rclone",
    "rclone.conf",
)
STATE_DIR = os.path.join(
    os.environ.get("XDG_STATE_HOME", os.path.join(HOME, ".local", "state")),
    "google-drive-share",
)
QUEUE_PATH = os.path.join(STATE_DIR, "links.json")
LOCK_PATH = os.path.join(STATE_DIR, "lock")
EXPIRE_SECONDS = 24 * 60 * 60


def notify(title, body="", icon="folder-cloud", urgency="normal"):
    try:
        args = [NOTIFY_SEND, "-a", "Google Drive", "-i", icon, "-u", urgency, title]
        if body:
            args.append(body)
        subprocess.run(
            args,
            timeout=10,
            check=False,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    except Exception:
        pass


def die(msg):
    notify("Google Drive", msg, icon="dialog-error", urgency="critical")
    print(msg, file=sys.stderr)
    sys.exit(1)


def ensure_state():
    os.makedirs(STATE_DIR, mode=0o700, exist_ok=True)
    try:
        os.chmod(STATE_DIR, 0o700)
    except OSError:
        pass


def acquire_lock():
    ensure_state()
    lock_file = open(LOCK_PATH, "w", encoding="utf-8")
    try:
        fcntl.flock(lock_file, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        lock_file.close()
        return None
    return lock_file


def load_queue():
    try:
        with open(QUEUE_PATH, encoding="utf-8") as f:
            data = json.load(f)
        return data if isinstance(data, list) else []
    except FileNotFoundError:
        return []
    except Exception:
        return []


def save_queue(items):
    ensure_state()
    fd, tmp = tempfile.mkstemp(dir=STATE_DIR, prefix="links.", suffix=".json")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(items, f, ensure_ascii=False, indent=2)
        os.chmod(tmp, 0o600)
        os.replace(tmp, QUEUE_PATH)
    finally:
        if os.path.exists(tmp):
            try:
                os.unlink(tmp)
            except OSError:
                pass


def load_rclone_remote():
    cp = configparser.RawConfigParser(strict=False)
    try:
        cp.read(CONFIG_PATH, encoding="utf-8")
    except Exception as e:
        die(f"Falha ao ler {CONFIG_PATH}: {e}")
    if not cp.has_section("gdrive"):
        die("Remote 'gdrive' não encontrado no rclone.conf.")
    sec = cp["gdrive"]
    client_id = sec.get("client_id", "").strip()
    client_secret = sec.get("client_secret", "").strip()
    try:
        token = json.loads(sec.get("token", "{}"))
    except Exception:
        token = {}
    refresh_token = token.get("refresh_token", "")
    if not (client_id and client_secret and refresh_token):
        die("Credenciais OAuth incompletas no remote 'gdrive'.")
    return client_id, client_secret, refresh_token


def get_access_token():
    client_id, client_secret, refresh_token = load_rclone_remote()
    data = urllib.parse.urlencode(
        {
            "client_id": client_id,
            "client_secret": client_secret,
            "refresh_token": refresh_token,
            "grant_type": "refresh_token",
        }
    ).encode()
    req = urllib.request.Request(
        "https://oauth2.googleapis.com/token",
        data=data,
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            payload = json.load(resp)
    except urllib.error.HTTPError as e:
        detail = e.read().decode("utf-8", "replace")[:300]
        raise RuntimeError(f"Falha ao renovar token OAuth ({e.code}): {detail}") from e
    except Exception as e:
        raise RuntimeError(f"Falha ao renovar token OAuth: {e}") from e
    access_token = payload.get("access_token")
    if not access_token:
        raise RuntimeError("Resposta OAuth sem access_token.")
    return access_token


def api_request(method, url, token):
    req = urllib.request.Request(
        url,
        headers={"Authorization": f"Bearer {token}"},
        method=method,
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            body = resp.read()
            return resp.status, (json.loads(body) if body else {})
    except urllib.error.HTTPError as e:
        if e.code == 404:
            return 404, {}
        detail = e.read().decode("utf-8", "replace")[:300]
        raise RuntimeError(f"Drive API {e.code}: {detail}") from e


def extract_file_id(link):
    parsed = urllib.parse.urlparse(link)
    query = urllib.parse.parse_qs(parsed.query)
    if query.get("id"):
        return query["id"][0]
    match = re.search(r"/d/([^/]+)", parsed.path or "")
    if match:
        return match.group(1)
    raise RuntimeError(f"Link sem file id: {link}")


def find_anyone_permissions(file_id, token):
    url = (
        "https://www.googleapis.com/drive/v3/files/"
        f"{urllib.parse.quote(file_id)}/permissions"
        "?fields=permissions(id,type,role)&supportsAllDrives=true"
    )
    _, payload = api_request("GET", url, token)
    return [
        p["id"]
        for p in payload.get("permissions", [])
        if p.get("type") == "anyone" and p.get("role") == "reader"
    ]


def delete_permission(file_id, permission_id, token):
    url = (
        "https://www.googleapis.com/drive/v3/files/"
        f"{urllib.parse.quote(file_id)}/permissions/"
        f"{urllib.parse.quote(permission_id)}?supportsAllDrives=true"
    )
    status, _ = api_request("DELETE", url, token)
    return status in (200, 204, 404)


def copy_to_clipboard(text):
    if not os.environ.get("WAYLAND_DISPLAY"):
        return False
    try:
        subprocess.run(
            [WL_COPY],
            input=text,
            text=True,
            timeout=10,
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        return True
    except Exception:
        return False


def share(raw_paths):
    lock = acquire_lock()
    if lock is None:
        die("Outra operação de compartilhamento/limpeza está em andamento.")

    try:
        token = get_access_token()
    except Exception as e:
        die(str(e))

    mount_prefix = MOUNT_DIR.rstrip(os.sep) + os.sep
    queue = load_queue()
    links = []
    errors = []

    for raw in raw_paths:
        if raw.startswith("file://"):
            raw = urllib.parse.unquote(urllib.parse.urlparse(raw).path)
        path = os.path.realpath(raw)
        if not path.startswith(mount_prefix):
            errors.append(
                f"Selecione um arquivo dentro de ~/GoogleDrive ({os.path.basename(raw)})."
            )
            continue
        rel = path[len(mount_prefix) :]
        if not rel or rel.startswith(".."):
            errors.append("Caminho inválido.")
            continue
        if not os.path.exists(path):
            errors.append(f"Arquivo não encontrado: {rel}")
            continue

        proc = subprocess.run(
            [RCLONE, "link", f"gdrive:{rel}"],
            capture_output=True,
            text=True,
            timeout=180,
        )
        if proc.returncode != 0:
            lines = (proc.stderr or proc.stdout).strip().splitlines()
            errors.append(
                f"rclone link falhou para {rel}: {lines[-1] if lines else 'erro'}"
            )
            continue
        urls = re.findall(r"https?://\S+", proc.stdout)
        if not urls:
            errors.append(f"rclone link não retornou URL para {rel}")
            continue
        link = urls[-1].rstrip(".,)")
        try:
            file_id = extract_file_id(link)
            permission_ids = find_anyone_permissions(file_id, token)
            if not permission_ids:
                raise RuntimeError("permissão pública recém-criada não encontrada")
            now = int(time.time())
            queue = [q for q in queue if q.get("file_id") != file_id]
            queue.append(
                {
                    "file_id": file_id,
                    "permission_ids": permission_ids,
                    "path": rel,
                    "url": link,
                    "created_at": now,
                    "expires_at": now + EXPIRE_SECONDS,
                }
            )
            links.append(link)
        except Exception as e:
            errors.append(f"Link criado para {rel}, mas falhou registrar expiração: {e}")

    if links:
        save_queue(queue)
        copied = copy_to_clipboard("\n".join(links))
        if copied:
            title = "Link copiado (expira em 1 dia)"
            body = "\n".join(links)
        else:
            title = "Link criado (expira em 1 dia)"
            body = "\n".join(links)
        notify(title, body, icon="insert-link")

    if errors:
        notify("Google Drive", "\n".join(errors), icon="dialog-error", urgency="critical")
        print("\n".join(errors), file=sys.stderr)
        return 1
    return 0


def cleanup():
    lock = acquire_lock()
    if lock is None:
        return 0

    queue = load_queue()
    now = int(time.time())
    due = [q for q in queue if int(q.get("expires_at", 0)) <= now]
    if not due:
        return 0

    try:
        token = get_access_token()
    except Exception as e:
        print(f"Google Drive cleanup: {e}", file=sys.stderr)
        return 1

    remaining = [q for q in queue if int(q.get("expires_at", 0)) > now]
    failed = False
    for entry in due:
        file_id = entry.get("file_id")
        permission_ids = entry.get("permission_ids") or []
        ok = bool(permission_ids)
        if not ok:
            print(
                f"Google Drive cleanup: entrada sem permissão para revogar: {entry}",
                file=sys.stderr,
            )
            failed = True
        for permission_id in permission_ids:
            try:
                if not delete_permission(file_id, permission_id, token):
                    ok = False
            except Exception as e:
                ok = False
                print(
                    "Google Drive cleanup: falha ao revogar "
                    f"{file_id}/{permission_id}: {e}",
                    file=sys.stderr,
                )
        if ok:
            print(f"Google Drive: link expirado revogado: {entry.get('path', file_id)}")
        else:
            failed = True
            remaining.append(entry)

    save_queue(remaining)
    return 1 if failed else 0


def main():
    if len(sys.argv) >= 2 and sys.argv[1] == "cleanup":
        return cleanup()
    if len(sys.argv) >= 3 and sys.argv[1] == "share":
        return share(sys.argv[2:])
    die("Uso: google-drive-share share <arquivo...> | cleanup")


if __name__ == "__main__":
    sys.exit(main())
