"""Injeta o accent do wallpaper (pywal) no QuickCSS do Equibop/Equicord."""

from pathlib import Path
import os
import re
import sys

BEGIN = "/* >>> wildos-equibop >>> */"
END = "/* <<< wildos-equibop <<< */"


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


def rgba(color, alpha):
    r, g, b = hex_rgb(color)
    return f"rgba({r}, {g}, {b}, {alpha})"


def generate_css(accent, accent_fg, bg, bg_alt, fg, dim):
    # Escala do accent do Discord: tons mais claros (100-460) puxam para o
    # texto; tons mais escuros (560-900) puxam para o fundo.
    brand = {
        "100": blend(fg, accent, 0.68),
        "160": blend(fg, accent, 0.58),
        "200": blend(fg, accent, 0.50),
        "260": blend(fg, accent, 0.42),
        "300": blend(fg, accent, 0.32),
        "360": blend(fg, accent, 0.22),
        "400": blend(fg, accent, 0.12),
        "460": blend(fg, accent, 0.06),
        "500": accent,
        "560": blend(bg, accent, 0.12),
        "600": blend(bg, accent, 0.24),
        "630": blend(bg, accent, 0.32),
        "645": blend(bg, accent, 0.38),
        "660": blend(bg, accent, 0.44),
        "700": blend(bg, accent, 0.56),
        "800": blend(bg, accent, 0.72),
        "900": blend(bg, accent, 0.85),
    }
    brand_lines = "\n".join(
        f"  --brand-{step}: {color};" for step, color in brand.items()
    )
    old_brand_lines = "\n".join(
        f"  --brand-experiment-{step}: {color};" for step, color in brand.items()
    )

    secondary_alt = blend(bg_alt, bg, 0.35)

    css = f"""{BEGIN}
/* Gerado pelo wildos-theme (pywal). Não edite o bloco; ele é reescrito ao
   trocar o wallpaper. Seu CSS fora dos marcadores é preservado. */

:root {{
  /* Paleta do desktop */
  --wildos-accent: {accent};
  --wildos-accent-fg: {accent_fg};
  --wildos-bg: {bg};
  --wildos-bg-alt: {bg_alt};
  --wildos-fg: {fg};
  --wildos-dim: {dim};

  /* Discord / Equibop */
{brand_lines}
{old_brand_lines}
  --brand-experiment: {accent};
  --brand-experiment-100: {brand["100"]};
  --brand-experiment-160: {brand["160"]};
  --brand-experiment-200: {brand["200"]};
  --brand-experiment-260: {brand["260"]};
  --brand-experiment-300: {brand["300"]};
  --brand-experiment-360: {brand["360"]};
  --brand-experiment-400: {brand["400"]};
  --brand-experiment-460: {brand["460"]};
  --brand-experiment-500: {accent};
  --brand-experiment-560: {brand["560"]};
  --brand-experiment-600: {brand["600"]};
  --brand-experiment-630: {brand["630"]};
  --brand-experiment-645: {brand["645"]};
  --brand-experiment-660: {brand["660"]};
  --brand-experiment-700: {brand["700"]};
  --brand-experiment-800: {brand["800"]};
  --brand-experiment-900: {brand["900"]};

  --background-primary: {bg};
  --background-secondary: {bg_alt};
  --background-secondary-alt: {secondary_alt};
  --background-tertiary: {bg};
  --background-accent: {accent};
  --background-floating: {bg_alt};
  --background-base-lowest: {bg};
  --background-base-low: {bg};
  --background-base-lower: {bg};
  --background-base: {bg};
  --background-surface-high: {bg_alt};
  --background-surface-higher: {secondary_alt};
  --background-surface-highest: {blend(fg, bg, 0.08)};
  --background-modifier-hover: {rgba(fg, 0.08)};
  --background-modifier-active: {rgba(fg, 0.14)};
  --background-modifier-selected: {rgba(accent, 0.24)};
  --background-modifier-accent: {rgba(fg, 0.12)};
  --background-message-hover: {rgba(fg, 0.05)};
  --channeltextarea-background: {bg_alt};

  --text-normal: {fg};
  --text-muted: {dim};
  --text-link: {accent};
  --text-brand: {accent};
  --header-primary: {fg};
  --header-secondary: {dim};
  --header-brand: {accent};
  --interactive-normal: {blend(fg, bg, 0.58)};
  --interactive-hover: {fg};
  --interactive-active: {fg};
  --interactive-muted: {dim};
  --focus-primary: {accent};
  --control-brand-foreground: {accent};
  --control-brand-foreground-new: {accent};
  --mention-background: {rgba(accent, 0.18)};
  --mention-foreground: {accent};

  /* system24 / midnight / monosquare */
  --rice-bg: {bg};
  --rice-fg: {fg};
  --rice-dim: {dim};
  --rice-accent: {accent};
  --bg-1: {blend(fg, bg, 0.10)};
  --bg-2: {blend(fg, bg, 0.05)};
  --bg-3: {bg_alt};
  --bg-4: {bg};
  --bg-floating: {bg_alt};
  --hover: {rgba(fg, 0.08)};
  --active: {rgba(fg, 0.16)};
  --active-2: {rgba(fg, 0.24)};
  --message-hover: {rgba(fg, 0.05)};
  --text-0: {accent_fg};
  --text-1: {fg};
  --text-2: {fg};
  --text-3: {fg};
  --text-4: {blend(fg, bg, 0.60)};
  --text-5: {dim};
  --border-light: {dim};
  --border: {dim};
  --border-hover: {accent};
  --button-border: {rgba(accent, 0.65)};
  --accent-1: {accent};
  --accent-2: {accent};
  --accent-3: {accent};
  --accent-4: {brand["360"]};
  --accent-5: {brand["560"]};
  --accent-new: {accent};
  --mention: linear-gradient(to right, {rgba(accent, 0.16)} 40%, transparent);
  --mention-hover: linear-gradient(to right, {rgba(accent, 0.10)} 40%, transparent);
}}

::selection {{
  background: var(--wildos-accent);
  color: var(--wildos-accent-fg);
}}

:focus-visible {{
  outline-color: var(--wildos-accent);
}}
{END}
"""
    # O tema ativo pode ser injetado depois do QuickCSS; !important nas
    # variáveis garante que a paleta do Wild OS vença a do tema base.
    return re.sub(
        r"(?m)^(\s+--[^:\n]+:[^;\n]+);$", r"\1 !important;", css
    )


def update_quick_css(path, css):
    current = path.read_text() if path.is_file() else ""
    pattern = re.compile(
        re.escape(BEGIN) + r".*?" + re.escape(END) + r"\n?", re.DOTALL
    )
    current = pattern.sub("", current)
    if current and not current.endswith("\n"):
        current += "\n"
    if current:
        current += "\n"
    updated = current + css
    if path.is_file() and path.read_text() == updated:
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    # Reescreve no mesmo inode para o watcher do Equicord detectar a mudança
    # e recarregar o QuickCSS sem Ctrl+R.
    path.write_text(updated)


def main(args):
    if len(args) < 6:
        raise SystemExit("uso: wildos-equibop accent accent_fg bg bg_alt fg dim")
    config = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
    app = config / "equibop"
    if not app.is_dir():
        return 0
    css = generate_css(*args[:6])
    update_quick_css(app / "settings/quickCss.css", css)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
