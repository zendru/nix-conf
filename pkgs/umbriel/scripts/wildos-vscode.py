"""Mantém o accent do VSCode sincronizado com o wallpaper (JSONC)."""

from pathlib import Path
import json
import os
import re
import sys


def hex_rgb(color):
    value = color.lstrip("#")
    if len(value) == 8:
        value = value[:6]
    return tuple(int(value[i:i + 2], 16) for i in (0, 2, 4))


def blend(fg, bg, alpha):
    """Mistura alpha do primeiro hex sobre o segundo hex."""
    f, b = hex_rgb(fg), hex_rgb(bg)
    return "#" + "".join(f"{round(fv * alpha + bv * (1 - alpha)):02x}"
                         for fv, bv in zip(f, b))


def strip_jsonc(text):
    out, i, n = [], 0, len(text)
    while i < n:
        c = text[i]
        if c == '"':
            j = i + 1
            while j < n:
                if text[j] == "\\":
                    j += 2
                elif text[j] == '"':
                    j += 1
                    break
                else:
                    j += 1
            out.append(text[i:j])
            i = j
        elif text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
        elif text.startswith("/*", i):
            j = text.find("*/", i + 2)
            i = n if j < 0 else j + 2
        else:
            out.append(c)
            i += 1
    cleaned = "".join(out)
    # Permite vírgula final em objetos/arrays, comum em settings.json do VSCode.
    cleaned = re.sub(r",(\s*[}\]])", r"\1", cleaned)
    return cleaned


def palette(accent, accent_fg, bg, bg_alt, fg, dim):
    hover = blend(fg, accent, 0.22)
    soft = blend(accent, bg, 0.24)
    softer = blend(accent, bg, 0.14)
    return {
        "activityBar.activeBorder": accent,
        "activityBar.foreground": fg,
        "activityBarBadge.background": accent,
        "activityBarBadge.foreground": accent_fg,
        "badge.background": accent,
        "badge.foreground": accent_fg,
        "button.background": accent,
        "button.foreground": accent_fg,
        "button.hoverBackground": hover,
        "checkbox.background": bg_alt,
        "checkbox.border": dim,
        "editorCursor.foreground": accent,
        "editor.selectionBackground": soft,
        "focusBorder": accent,
        "inputOption.activeBackground": softer,
        "inputOption.activeBorder": accent,
        "list.activeSelectionBackground": accent,
        "list.activeSelectionForeground": accent_fg,
        "list.focusHighlightForeground": accent,
        "list.highlightForeground": accent,
        "list.hoverBackground": softer,
        "list.inactiveSelectionBackground": softer,
        "panelTitle.activeBorder": accent,
        "panelTitle.activeForeground": fg,
        "progressBar.background": accent,
        "sash.hoverBorder": accent,
        "scrollbarSlider.activeBackground": blend(accent, bg, 0.45),
        "scrollbarSlider.hoverBackground": blend(accent, bg, 0.35),
        "statusBar.background": bg_alt,
        "statusBar.foreground": fg,
        "statusBar.hoverBackground": softer,
        "tab.activeBorderTop": accent,
        "tab.hoverBackground": softer,
        "terminalCursor.foreground": accent,
        "textLink.activeForeground": hover,
        "textLink.foreground": accent,
        "titleBar.activeBackground": bg,
        "titleBar.activeForeground": fg,
        "titleBar.inactiveBackground": bg,
        "titleBar.inactiveForeground": dim,
    }


def update_settings(path, colors):
    if not path.is_file():
        return False
    try:
        data = json.loads(strip_jsonc(path.read_text()))
        if not isinstance(data, dict):
            return False
    except (ValueError, OSError):
        return False
    custom = data.get("workbench.colorCustomizations")
    if not isinstance(custom, dict):
        custom = {}
    custom.update(colors)
    data["workbench.colorCustomizations"] = custom
    tmp = path.with_name(path.name + f".{os.getpid()}.tmp")
    tmp.write_text(json.dumps(data, indent=4, ensure_ascii=False) + "\n")
    tmp.replace(path)
    return True


def main(args):
    if len(args) < 6:
        raise SystemExit("uso: wildos-vscode accent accent_fg bg bg_alt fg dim")
    colors = palette(*args[:6])
    config = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
    changed = 0
    for name in ("Code", "Code - OSS", "VSCodium"):
        settings = config / name / "User/settings.json"
        if update_settings(settings, colors):
            changed += 1
    if not changed:
        # Cria só se existir o diretório do app ou se Code já foi usado.
        code_dir = config / "Code/User"
        if (config / "Code").is_dir():
            code_dir.mkdir(parents=True, exist_ok=True)
            settings = code_dir / "settings.json"
            settings.write_text(json.dumps(
                {"workbench.colorCustomizations": colors}, indent=4, ensure_ascii=False) + "\n")
            changed = 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
