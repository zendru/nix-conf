import sys
import subprocess
import tomllib
from collections import deque
from pathlib import Path

import gi
import psutil

gi.require_version("GtkLayerShell", "0.1")
gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
from gi.repository import GtkLayerShell as Layer, Gdk, GLib, Gtk, Pango
from metrics import Graphics, System, Rates
from audio import Audio


def style(widget, name):
    widget.get_style_context().add_class(name)
    return widget


def box(vertical=False, spacing=10, equal=False):
    return Gtk.Box(orientation=Gtk.Orientation.VERTICAL if vertical else Gtk.Orientation.HORIZONTAL,
                   spacing=spacing, homogeneous=equal)


def label(text="", css="value", align=0):
    item = style(Gtk.Label(label=text, xalign=align), css)
    item.set_ellipsize(Pango.EllipsizeMode.END)
    item.set_max_width_chars(44)
    return item


def button(text, callback, css="action"):
    item = style(Gtk.Button(label=text), css)
    item.connect("clicked", lambda _: callback())
    return item


def select(widget, selected):
    ctx = widget.get_style_context()
    (ctx.add_class if selected else ctx.remove_class)("selected")


def launch(*argv):
    subprocess.run(["wildos-detach", argv[0], *argv], check=True)
    Gtk.main_quit()


def actions(parent, commands):
    row = box(equal=True)
    for text, args in commands:
        row.add(button(text, lambda a=args: launch(*a)))
    parent.add(row)


class Details(Gtk.Box):
    def __init__(self, spacing=11):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=spacing)
        self.items = []

    def update(self, rows):
        if len(rows) != len(self.items):
            for child in self.get_children():
                child.destroy()
            self.items.clear()
            for _ in rows:
                row = box()
                key, value = label(css="subtle"), label(align=1)
                value.set_max_width_chars(32)
                row.pack_start(key, True, True, 0)
                row.pack_end(value, False, False, 0)
                self.add(row)
                self.items.append((key, value))
            self.show_all()
        for widgets, pair in zip(self.items, rows):
            for widget, text in zip(widgets, pair):
                if widget.get_text() != text:
                    widget.set_text(text)
                    widget.set_tooltip_text(text)


class MetricCard(Gtk.Box):
    def __init__(self, compact=False):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=7 if compact else 13)
        style(self, "card")
        header = box()
        self.title = label()
        self.percent = label(css="large")
        header.pack_start(self.title, True, True, 0)
        header.add(self.percent)
        self.add(header)
        self.chart = Gtk.DrawingArea(height_request=42 if compact else 78)
        style(self.chart, "accent")
        self.chart.connect("draw", self.draw)
        self.add(self.chart)
        self.caption = label(css="subtle")
        self.add(self.caption)
        self.add(Gtk.Separator())
        self.details = Details(spacing=7 if compact else 11)
        self.add(self.details)
        self.samples = ()

    def draw(self, widget, cr):
        width, height = widget.get_allocated_width(), widget.get_allocated_height()
        color = widget.get_style_context().get_color(Gtk.StateFlags.NORMAL)
        cr.set_source_rgba(color.red, color.green, color.blue, .18)
        cr.set_line_width(1)
        for y in range(5):
            cr.move_to(0, y * height / 4)
            cr.line_to(width, y * height / 4)
        cr.stroke()
        samples = self.samples
        if not samples:
            return
        # Expande a escala de tempo conforme os dados chegam, sem preencher
        # o período anterior à abertura com amostras fictícias.
        intervals = max(1, len(samples) - 1)
        for i, value in enumerate(samples):
            x = width * i / intervals if len(samples) > 1 else width
            y = 2 + (height - 4) * (1 - value / 100)
            cr.line_to(x, y)
        cr.set_source_rgba(color.red, color.green, color.blue, 1)
        cr.set_line_width(2)
        cr.stroke_preserve()
        cr.line_to(width, height)
        cr.line_to(0 if len(samples) > 1 else width, height)
        cr.close_path()
        cr.set_source_rgba(color.red, color.green, color.blue, .12)
        cr.fill()
        cr.arc(x - 3, y, 3, 0, 6.284)
        cr.set_source_rgba(color.red, color.green, color.blue, 1)
        cr.fill()

    def update(self, value, title, rows, samples):
        self.samples = samples
        self.title.set_text(title)
        self.percent.set_text(f"{value:.0f}%" if value is not None else "—")
        count = len(samples)
        text = "Sem leitura" if not count else f"{count} de 60 amostras"
        self.caption.set_text(f"{text}   ·   1 por segundo   ·   0–100%")
        self.details.update(rows)
        self.chart.queue_draw()


class Monitor:
    def __init__(self, panel, current):
        self.system = System()
        self.graphics = Graphics()
        self.current = current
        self.tabs = {}
        tabs = box(equal=True, spacing=7)
        panel.add(tabs)
        for name in ("CPU", "GPU", "RAM", "Discos"):
            tab = button("", lambda key=name: self.show(key), "tab")
            tabs.add(tab)
            self.tabs[name] = tab
            tab.set_label(name)
        self.history = {key: deque(maxlen=60) for key in (*self.tabs, *self.graphics.devices) if key != "GPU"}

        self.card = MetricCard()
        panel.add(self.card)
        self.gpu_view = Gtk.ScrolledWindow()
        self.gpu_view.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        self.gpu_view.set_propagate_natural_height(True)
        self.gpu_view.set_max_content_height(700)
        self.gpu_view.set_no_show_all(True)
        panel.add(self.gpu_view)
        gpu_list = box(True)
        self.gpu_view.add(gpu_list)
        self.gpu_cards = {key: MetricCard(compact=True) for key in self.graphics.devices}
        for card in self.gpu_cards.values():
            gpu_list.add(card)
        gpu_list.add(label("Apps detectados por atividade dos motores / VRAM residente", "subtle")
                     if self.gpu_cards else label("GPU sem telemetria disponível", "subtle"))
        gpu_list.show_all()
        self.card.show_all()
        self.card.set_no_show_all(True)

        actions(panel, [("󰆍  btop", ("kitty", "-e", "btop")),
                        ("󰄨  Mission Center", ("missioncenter",))])
        self.tick()
        GLib.timeout_add(1000, self.tick)

    def show(self, name):
        if self.current == "GPU" and name != "GPU":
            self.graphics.previous.clear()
            self.graphics.last_sample = None
        self.current = name
        for key, tab in self.tabs.items():
            select(tab, key == name)
        self.gpu_view.set_visible(name == "GPU")
        self.card.set_visible(name != "GPU")
        if name == "GPU":
            processes = self.graphics.processes()
            for key, card in self.gpu_cards.items():
                title, rows = self.graphics.details(key, processes.get(key))
                card.update(self.gpu_usage[key], title, rows, self.history[key])
        else:
            self.card.update(*self.data[name], self.history[name])

    def tick(self):
        self.data = self.system.sample()
        self.gpu_usage = self.graphics.usage()
        usage_by_tab = {name: sample[0] for name, sample in self.data.items()}
        for name, usage in (usage_by_tab | self.gpu_usage).items():
            if usage is not None:
                self.history[name].append(usage)
        for name, tab in self.tabs.items():
            values = self.gpu_usage.values() if name == "GPU" else [usage_by_tab[name]]
            display = " / ".join(f"{value:.0f}%" if value is not None else "—" for value in values) or "—"
            tab.set_label(f"{name}\n{display}")
            tab.get_child().set_justify(Gtk.Justification.CENTER)
        self.show(self.current)
        return True


class Network:
    def __init__(self, panel):
        gi.require_version("NM", "1.0")
        from gi.repository import NM
        self.nm = NM.Client.new(None)
        self.rates = Rates()
        self.selected = None
        self.signature = None
        self.devices = box(True, 6)
        scroll = Gtk.ScrolledWindow()
        scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        scroll.set_propagate_natural_height(True)
        scroll.set_max_content_height(236)
        scroll.add(self.devices)
        panel.add(scroll)
        card = style(box(True, 12), "card")
        panel.add(card)
        header = box()
        self.name = label(css="accent")
        self.copy = button("󰅌  Copiar IP", self.copy_ip)
        header.pack_start(self.name, True, True, 0)
        header.add(self.copy)
        card.add(header)
        self.details = Details()
        card.add(self.details)
        actions(panel, [("󰢹  Remmina", ("remmina",)),
                        ("󰒓  Conexões", ("nm-connection-editor",))])
        self.tick()
        GLib.timeout_add(1000, self.tick)

    def copy_ip(self):
        if self.ip:
            clipboard = Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD)
            clipboard.set_text(self.ip, -1)
            clipboard.store()
            self.copy.set_label("  Copiado")
            GLib.timeout_add(1500, self.reset)

    def reset(self):
        self.copy.set_label("󰅌  Copiar IP")
        return False

    def show(self, iface):
        if self.selected != iface:
            self.reset()
        self.selected = iface
        for key, item in self.buttons.items():
            select(item, key == iface)
        self.ip = None
        if iface is None:
            self.name.set_text("Sem interfaces disponíveis")
            self.details.update([])
        else:
            dev = self.by_name[iface]
            cfg, v6 = dev.get_ip4_config(), dev.get_ip6_config()
            addresses = cfg.get_addresses() if cfg else []
            ipv6 = v6.get_addresses() if v6 else []
            self.ip = (addresses or ipv6)[0].get_address() if addresses or ipv6 else None
            self.name.set_text(iface)
            def listing(items):
                return ", ".join(f"{a.get_address()}/{a.get_prefix()}" for a in items) or "—"
            rows = [("IPv4", listing(addresses)), ("IPv6", listing(ipv6)),
                    ("Gateway", (cfg and cfg.get_gateway()) or (v6 and v6.get_gateway()) or "—"),
                    ("DNS", ", ".join(ns for config in (cfg, v6) if config
                                     for ns in (config.get_nameservers() or [])) or "—")]
            if hasattr(dev, "get_speed") and dev.get_speed():
                rows.append(("Link", f"{dev.get_speed()} Mb/s"))
            down, up = self.traffic.get(iface, ("—", "—"))
            rows.append(("↓ Recebido  /  ↑ Enviado", f"{down}  /  {up}"))
            self.details.update(rows)
        self.copy.set_sensitive(bool(self.ip))

    def tick(self):
        main = self.nm.get_primary_connection()
        self.by_name = {d.get_iface(): d for d in self.nm.get_devices() if d.get_iface() != "lo"}
        self.traffic = {i: self.rates.sample(i, io.bytes_recv, io.bytes_sent)
                        for i, io in psutil.net_io_counters(pernic=True).items() if i in self.by_name}
        devices = []
        for iface, dev in self.by_name.items():
            con = dev.get_active_connection()
            cfg = dev.get_ip4_config()
            ip = cfg.get_addresses()[0].get_address() if cfg and cfg.get_addresses() else ""
            primary = bool(main and con == main)
            kind = {"ethernet": "Cabo", "wifi": "Wi-Fi", "bridge": "Ponte",
                    "tun": "Túnel", "wireguard": "WireGuard"}.get(dev.get_type_description(), "Rede")
            title = con.get_id() if con else iface
            if kind == "Túnel" and title == iface:
                if iface.startswith("tailscale"):
                    title = "Tailscale"
                elif iface.startswith("zt"):
                    title = "ZeroTier"
            status = ip or ("Ativa" if con else "Desconectada")
            devices.append((not primary, not bool(con), iface, title, kind, status))
        # Prioriza a rota principal e as redes de trabalho antes das pontes locais.
        devices.sort(key=lambda d: (d[0], d[1], d[4] == "Ponte", d[2]))
        if devices != self.signature:
            self.signature = devices
            for child in self.devices.get_children():
                child.destroy()
            self.buttons = {}
            for secondary, _, iface, title, kind, status in devices:
                item = style(Gtk.Button(), "device")
                item.connect("clicked", lambda _, i=iface: self.show(i))
                row = box()
                name = label(title)
                name.set_max_width_chars(20)
                row.pack_start(name, True, True, 0)
                row.add(label(("● " if not secondary else "") + kind, "accent" if not secondary else "subtle"))
                row.add(label(status, "subtle"))
                item.set_tooltip_text(f"{title} · {iface}" + ("" if secondary else " · Principal"))
                item.add(row)
                self.devices.add(item)
                self.buttons[iface] = item
            self.devices.show_all()
        self.show(self.selected if self.selected in self.by_name else next(iter(self.buttons), None))
        return True


def theme():
    colors = {}
    try:
        colors = tomllib.loads((Path.home() / ".config/umbriel/colors.toml").read_text())["colors"]
    except (OSError, ValueError, KeyError):
        pass
    css = ""
    for var, name, default in (("fg", "text_primary", "#e6e1e5"), ("bg", "background", "#12141a"),
                               ("accent", "accent_primary", "#8ab4f8")):
        css += f"@define-color {var} {colors.get(name, default)[:7]};\n"
    provider = Gtk.CssProvider()
    provider.load_from_data((css + Path(__file__).with_name("style.css").read_text()).encode())
    Gtk.StyleContext.add_provider_for_screen(Gdk.Screen.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_USER)


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "system"
    right_side = mode in ("network", "audio")
    theme()
    window = Gtk.Window()
    window.set_visual(window.get_screen().get_rgba_visual())
    Layer.init_for_window(window)
    Layer.set_namespace(window, "wildos-panel")
    Layer.set_layer(window, Layer.Layer.OVERLAY)
    Layer.set_exclusive_zone(window, -1)
    Layer.set_keyboard_mode(window, Layer.KeyboardMode.EXCLUSIVE)
    for edge in (Layer.Edge.TOP, Layer.Edge.BOTTOM, Layer.Edge.LEFT, Layer.Edge.RIGHT):
        Layer.set_anchor(window, edge, True)
    outside = Gtk.EventBox(visible_window=False)
    window.add(outside)
    panel = box(True, 14)
    panel.set_name("panel")
    panel.set_size_request(448, -1)
    panel.set_valign(Gtk.Align.START)
    panel.set_halign(Gtk.Align.END if right_side else Gtk.Align.START)
    panel.set_margin_top(49)
    panel.set_margin_start(12 if right_side else 110)
    panel.set_margin_end(14)
    outside.add(panel)
    def dismiss(_, event):
        x, y = panel.translate_coordinates(window, 0, 0)
        if not (x <= event.x < x + panel.get_allocated_width()
                and y <= event.y < y + panel.get_allocated_height()):
            Gtk.main_quit()
    outside.connect("button-press-event", dismiss)
    window.connect("key-press-event", lambda _, e: Gtk.main_quit() if e.keyval == Gdk.KEY_Escape else False)
    window.connect("destroy", Gtk.main_quit)
    titles = {
        "network": ("Redes", "●  Principal"),
        "audio": ("Áudio", "●  PipeWire"),
    }
    title_txt, badge_txt = titles.get(mode, ("Sistema", "●  Ao vivo"))
    header = box()
    header.pack_start(label(title_txt, "title"), True, True, 0)
    header.add(label(badge_txt, "accent"))
    header.add(button("×", Gtk.main_quit, "close"))
    panel.add(header)
    if mode == "network":
        Network(panel)
    elif mode == "audio":
        Audio(panel, launch)
    else:
        Monitor(panel, sys.argv[2] if sys.argv[2:3] and sys.argv[2] in ("GPU", "RAM", "Discos") else "CPU")
    window.show_all()
    Gtk.main()


if __name__ == "__main__":
    main()
