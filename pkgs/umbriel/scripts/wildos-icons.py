"""Gera WildOS-Papirus e WildOS-Breeze sem alterar os temas do sistema."""

from pathlib import Path
import hashlib
import os
import re
import subprocess
import sys
import tempfile


ICONS = Path("/run/current-system/sw/share/icons")
BREEZE = ICONS / "breeze-dark"
PAPIRUS = ICONS / "Papirus-Dark"
LOCAL = Path.home() / ".local/share/icons"
APPS = {
    "apps/colloid": "Colloid-Dark/apps/scalable",
    "apps/symbolic": "Colloid-Dark/apps/symbolic",
    "apps/papirus": "Papirus-Dark/48x48/apps",
}


def generate_breeze(dest, accent):
    index = (BREEZE / "index.theme").read_text()
    directories = re.search(r"^Directories=(.+)$", index, re.M)[1].split(",")
    # Alguns apps têm os mesmos nomes das ações (edit-clear, system-run,
    # color-picker...). Preserve os controles monocromáticos nas barras.
    apps = {icon.stem for path in APPS.values()
            for icon in (ICONS / path).glob("*.svg")}
    for directory in directories:
        source = BREEZE / directory
        target = dest / directory
        for icon in source.glob("*.svg"):
            data = icon.read_bytes()
            if b"ColorScheme-Accent" not in data:
                # O KDE tenta prefixos antes da herança: go-previous → go.svg.
                name = icon.stem
                while name and name not in apps:
                    name = name.rpartition("-")[0]
                if directory.startswith(("actions/", "status/")) and name:
                    target.mkdir(parents=True, exist_ok=True)
                    (target / icon.name).symlink_to(icon)
                continue
            target.mkdir(parents=True, exist_ok=True)
            (target / icon.name).write_bytes(
                re.sub(b"#3daee9", accent.encode(), data, flags=re.I)
            )
        # Os tamanhos HiDPI do Breeze são aliases do mesmo diretório.
        if target.exists():
            for alias in source.parent.glob(source.name + "@*x"):
                if alias.is_symlink() and alias.samefile(source):
                    (target.parent / alias.name).symlink_to(target.name)

    index = re.sub(r"^Name\[.*?\]=.*\n", "", index, flags=re.M)
    index = re.sub(r"^Name=.*$", "Name=Wild OS Breeze", index, flags=re.M)
    index = re.sub(r"^Inherits=.*$", "Inherits=breeze-dark,Colloid-Dark,"
                   "Papirus-Dark,Adwaita,hicolor", index, flags=re.M)
    # Os aplicativos entram depois das ações e antes da herança do Breeze.
    # O GTK4 precisa do nome simbólico exato para web-browser-symbolic.
    (dest / "apps").mkdir(exist_ok=True)
    for directory, source in APPS.items():
        (dest / directory).symlink_to(ICONS / source)
        size = 16 if directory == "apps/symbolic" else 48
        index += (f"\n[{directory}]\nSize={size}\nContext=Applications\n"
                  f"Type=Scalable\nMinSize={min(size, 32)}\nMaxSize=512\n")
    (dest / "apps/dolphin").mkdir()
    (dest / "apps/dolphin/org.kde.dolphin.svg").symlink_to("../../places/48/folder.svg")
    index += "\n[apps/dolphin]\nSize=24\nType=Scalable\nMinSize=16\nMaxSize=512\nContext=Applications\n"
    index = re.sub(r"^Directories=.*$", "Directories=apps/dolphin," + ",".join([*directories, *APPS]),
                   index, flags=re.M)
    (dest / "index.theme").write_text(index)


def generate_papirus(dest, accent):
    index = (PAPIRUS / "index.theme").read_text()
    index = re.sub(r"^Name=.*$", "Name=Wild OS Papirus", index, flags=re.M)
    index = re.sub(r"^Inherits=.*$", "Inherits=Papirus-Dark,Colloid-Dark,Adwaita,hicolor",
                   index, flags=re.M)
    (dest / "index.theme").write_text(index)

    # Três tons do Papirus: capa, aba traseira e desenho sobre a capa.
    rgb = bytes.fromhex(accent[1:])

    def shade(factor):
        return "#" + bytes(round(c * factor) for c in rgb).hex()

    luminance = sum(w * (v / 255 / 12.92 if v <= 10 else ((v / 255 + .055) / 1.055) ** 2.4)
                    for w, v in zip((.2126, .7152, .0722), rgb))
    symbol = "#ffffff" if luminance < .18 else shade(.25)
    back = shade(.77)
    blue = re.compile(r"^(folder|user)-blue[.-]")
    for size in PAPIRUS.iterdir():
        if not size.is_dir():
            continue
        root = dest / size.name
        if size.name.endswith("@2x"):
            root.symlink_to(size.name.removesuffix("@2x"))
            continue
        if not (size / "places/folder-blue.svg").exists():
            root.symlink_to(size)
            continue
        root.mkdir()
        for group in size.iterdir():
            # Os demais aplicativos vêm por herança. Em alguns tamanhos
            # "categories" é um atalho para "apps".
            if group.name not in ("places", "apps", "categories"):
                (root / group.name).symlink_to(group)
        dolphin = size / "apps/org.kde.dolphin.svg"
        if dolphin.is_file():
            (root / "apps").mkdir()
            svg = dolphin.read_text().replace("#127bdc", accent).replace("#1f6394", back)
            (root / "apps" / dolphin.name).write_text(svg)
        places = root / "places"
        places.mkdir()
        for icon in (size / "places").iterdir():
            target = places / icon.name
            link = icon.readlink() if icon.is_symlink() else None
            # Apenas os atalhos padrão mudam de cor. As variantes escolhidas
            # manualmente (folder-blue, folder-red etc.) continuam intactas.
            if link and blue.match(link.name) and not blue.match(icon.name):
                svg = icon.read_text().replace("#5294e2", accent)
                target.write_text(svg.replace("#4877b1", back).replace("#1d344f", symbol))
            elif icon.name == "folder.svg":
                target.write_text((icon.parent / "folder-blue.svg").read_text().replace("#5294e2", accent))
            else:
                target.symlink_to(link if link and link.parent == Path(".") else icon)


def update(theme, generate, accent, sources):
    signature = "\n".join(str(p.resolve(strict=True)) for p in sources)
    if ((theme / "index.theme").is_file()
            and (theme / ".wildos-accent").is_file()
            and (theme / ".wildos-accent").read_text().strip() == accent
            and (theme / ".wildos-source").is_file()
            and (theme / ".wildos-source").read_text() == signature):
        return

    theme.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=theme.parent) as tmp:
        dest = Path(tmp) / theme.name
        dest.mkdir()
        generate(dest, accent)
        (dest / ".wildos-accent").write_text(accent + "\n")
        (dest / ".wildos-source").write_text(signature)
        # Troca atômica: a bandeja nunca vê uma pasta ausente ou incompleta.
        if theme.exists():
            subprocess.run(["mv", "-T", "--exchange", dest, theme], check=True)
        else:
            dest.rename(theme)


def selected_theme(state):
    if (state / "icon-theme").is_file():
        saved = (state / "icon-theme").read_text().strip()
        if saved:
            return saved
    gtk = Path.home() / ".config/gtk-3.0/settings.ini"
    if gtk.is_file():
        for line in gtk.read_text().splitlines():
            if line.startswith("gtk-icon-theme-name="):
                return line.split("=", 1)[1].strip() or "WildOS-Papirus"
    return "WildOS-Papirus"


def sync_dolphin_icon(accent=None):
    """Atualiza só o ícone do Dolphin da Waybar e devolve o caminho versionado."""
    config_home = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
    state = config_home / "wildos"
    state.mkdir(parents=True, exist_ok=True)
    if (state / "icon-theme").is_file():
        theme = (state / "icon-theme").read_text().strip() or "WildOS-Papirus"
    else:
        theme = selected_theme(state)
    if theme in ("WildOS-Papirus", "WildOS-Breeze"):
        if not accent:
            stamp = LOCAL / theme / ".wildos-accent"
            accent = stamp.read_text().strip() if stamp.is_file() else "#3BA894"
    if theme == "WildOS-Papirus":
        rgb = bytes.fromhex(accent[1:])
        back = "#" + bytes(round(c * .77) for c in rgb).hex()
        data = (PAPIRUS / "48x48/apps/org.kde.dolphin.svg").read_text().replace(
            "#127bdc", accent).replace("#1f6394", back).encode()
    elif theme == "WildOS-Breeze":
        data = re.sub(b"#3daee9", accent.encode(),
                      (BREEZE / "places/48/folder.svg").read_bytes(), flags=re.I)
    else:
        data = None
        roots = (ICONS, Path("/usr/share/icons"), LOCAL, Path.home() / ".icons")
        for root in roots:
            for rel in ("48x48/apps/org.kde.dolphin.svg", "places/48/folder.svg",
                        "apps/scalable/org.kde.dolphin.svg"):
                icon = root / theme / rel
                if icon.is_file():
                    data = icon.read_bytes()
                    break
            if data is not None:
                break
        if data is None:
            return None
    key = hashlib.sha256(data).hexdigest()[:16]
    target = state / f"dolphin-{key}.svg"
    tmp = state / f".dolphin-{key}.{os.getpid()}.tmp"
    tmp.write_bytes(data)
    tmp.replace(target)
    stable = state / "dolphin.svg"
    tmp_stable = state / f".dolphin.{os.getpid()}.tmp"
    tmp_stable.write_bytes(data)
    tmp_stable.replace(stable)
    for old in state.glob("dolphin-*.svg"):
        if old != target:
            old.unlink(missing_ok=True)
    return str(target)


def main(accent):
    if not re.fullmatch(r"#[0-9a-fA-F]{6}", accent):
        raise ValueError("Cor de destaque inválida")
    update(LOCAL / "WildOS-Papirus", generate_papirus, accent,
           [Path(__file__), PAPIRUS / "index.theme"])
    update(LOCAL / "WildOS-Breeze", generate_breeze, accent,
           [Path(__file__), BREEZE / "index.theme", *(ICONS / p for p in APPS.values())])


if __name__ == "__main__":
    if len(sys.argv) >= 2 and sys.argv[1] == "--dolphin":
        path = sync_dolphin_icon(sys.argv[2] if len(sys.argv) > 2 else None)
        if path:
            print(path)
        sys.exit(0)
    main(sys.argv[1])
