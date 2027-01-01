import json
import subprocess

from gi.repository import GLib, Gtk, Pango


APP_LABELS = {
    "ai.moeru.airi": "AIRI (Iru)",
    "equibop": "Discord (Equibop)",
    "firefox": "Firefox",
    "google-chrome": "Google Chrome",
    "chromium": "Chromium",
    "haruna": "Haruna",
    "mpv": "MPV",
    "spotify": "Spotify",
    "FreeRDP": "Remmina / RDP",
}

HIDDEN_SINKS = {"jamesdsp_sink", "airi_mic_sink"}
HIDDEN_STREAM_PREFIXES = (
    "jamesdsp",
    "wildos-echo-cancel",
    "wildos_eq_",
    "echo-cancel",
    "ee_soe_",
    "easyeffects",
)


def _cubic_pct(volumes):
    if not volumes:
        return 0
    peak = max(float(v) for v in volumes)
    if peak <= 0:
        return 0
    return int(round((peak ** (1.0 / 3.0)) * 100.0))


def _friendly_device_name(props, kind):
    name = props.get("node.name") or ""
    desc = (props.get("node.description") or props.get("node.nick") or name or "Dispositivo").strip()
    nick = (props.get("node.nick") or "").strip()

    if name == "wildos-echo-cancel-source":
        return "Microfone (cancelamento de eco)", "Filtro"
    if name == "wildos_eq_caixinha":
        return "Caixinha 2.0 EQ (P2 traseiro)", "EQ"
    if name == "wildos_eq_fone":
        return "Fone EQ (P2 frontal)", "EQ"
    if name == "airi_mic_source":
        return "Microfone Virtual da Iru", "AIRI"
    if "analog-stereo" in name:
        short = "Fone / Caixa (Analógico)" if kind == "sink" else "Microfone direto (Analógico)"
        return short, nick or "Analógico"
    if "hdmi" in name.lower():
        if "MLT TL001" in desc or "MLT TL001" in nick:
            return "Monitor Esquerdo (HDMI · 60 Hz)", "RX 5500 XT"
        if "Navi 31" in desc or "0a_00" in name:
            return "Monitor Direito (HDMI · 75 Hz)", "RX 7600"
        return desc, "HDMI"
    if "bluez" in name.lower():
        return desc, "Bluetooth"
    if "usb" in name.lower():
        return desc, "USB"
    return desc, ("Saída" if kind == "sink" else "Entrada")


def _friendly_app_name(props):
    app = (props.get("application.name") or props.get("node.name") or "Aplicativo").strip()
    media = (props.get("media.name") or "").strip()
    title = APP_LABELS.get(app, APP_LABELS.get(app.lower(), app))
    if media and media.lower() not in ("playback", "audio", "audio stream", app.lower(), title.lower()):
        return f"{title} · {media}"
    return title


class PipeWireAudio:
    def snapshot(self):
        try:
            raw = subprocess.check_output(["pw-dump"], timeout=4)
            objs = json.loads(raw)
        except Exception:
            return {"sinks": [], "sources": [], "streams": [], "default_sink": None, "default_source": None}

        default_sink_name = None
        default_source_name = None
        sinks = []
        sources = []
        streams = []

        for obj in objs:
            otype = obj.get("type")
            if otype == "PipeWire:Interface:Metadata":
                mprops = obj.get("props") or {}
                if mprops.get("metadata.name") == "default":
                    for entry in obj.get("metadata") or []:
                        key = entry.get("key")
                        val = entry.get("value")
                        vname = val.get("name") if isinstance(val, dict) else None
                        if key == "default.audio.sink" and vname:
                            default_sink_name = vname
                        elif key == "default.configured.audio.sink" and vname and not default_sink_name:
                            default_sink_name = vname
                        elif key == "default.audio.source" and vname:
                            default_source_name = vname
                        elif key == "default.configured.audio.source" and vname and not default_source_name:
                            default_source_name = vname
                continue

            if otype != "PipeWire:Interface:Node":
                continue
            info = obj.get("info") or {}
            props = info.get("props") or {}
            mc = props.get("media.class", "")
            if mc not in ("Audio/Sink", "Audio/Source", "Stream/Output/Audio"):
                continue

            nid = obj.get("id")
            node_name = props.get("node.name") or ""
            state = info.get("state") or ""
            params = info.get("params") or {}
            pprops = params.get("Props") or []
            vols = None
            mute = False
            for pp in pprops:
                if "channelVolumes" in pp:
                    vols = pp["channelVolumes"]
                if "mute" in pp:
                    mute = bool(pp["mute"])
            pct = _cubic_pct(vols)

            if mc == "Audio/Sink":
                if node_name in HIDDEN_SINKS:
                    continue
                title, badge = _friendly_device_name(props, "sink")
                sinks.append({
                    "id": nid,
                    "name": node_name,
                    "title": title,
                    "badge": badge,
                    "full_desc": props.get("node.description") or node_name,
                    "vol": pct,
                    "mute": mute,
                    "state": state,
                })
            elif mc == "Audio/Source":
                if node_name.endswith(".monitor"):
                    continue
                title, badge = _friendly_device_name(props, "source")
                sources.append({
                    "id": nid,
                    "name": node_name,
                    "title": title,
                    "badge": badge,
                    "full_desc": props.get("node.description") or node_name,
                    "vol": pct,
                    "mute": mute,
                    "state": state,
                })
            elif mc == "Stream/Output/Audio":
                lname = node_name.lower()
                lapp = (props.get("application.name") or "").lower()
                if any(lname.startswith(p) or lapp.startswith(p) for p in HIDDEN_STREAM_PREFIXES):
                    continue
                streams.append({
                    "id": nid,
                    "title": _friendly_app_name(props),
                    "vol": pct,
                    "mute": mute,
                    "active": state == "running",
                })

        sink_names = {item["name"] for item in sinks}
        if "wildos_eq_caixinha" in sink_names:
            sinks = [i for i in sinks if i["name"] != "alsa_output.pci-0000_0c_00.4.pro-output-0"]
        if "wildos_eq_fone" in sink_names:
            sinks = [i for i in sinks if i["name"] != "alsa_output.pci-0000_0c_00.4.pro-output-2"]

        source_names = {item["name"] for item in sources}
        if "wildos-echo-cancel-source" in source_names:
            sources = [i for i in sources if i["name"] != "alsa_input.pci-0000_0c_00.4.pro-input-0"]

        for item in sinks:
            item["default"] = item["name"] == default_sink_name
        for item in sources:
            item["default"] = item["name"] == default_source_name

        sinks.sort(key=lambda d: (not d["default"], d["title"].lower()))
        sources.sort(key=lambda d: (not d["default"], d["title"].lower()))
        streams.sort(key=lambda s: (not s["active"], s["title"].lower(), s["id"]))

        default_sink = next((d for d in sinks if d["default"]), sinks[0] if sinks else None)
        default_source = next((d for d in sources if d["default"]), sources[0] if sources else None)
        return {
            "sinks": sinks,
            "sources": sources,
            "streams": streams,
            "default_sink": default_sink,
            "default_source": default_source,
        }

    def set_default(self, node_id):
        subprocess.Popen(["wpctl", "set-default", str(node_id)])

    def set_volume(self, target, percent, unmute=True):
        pct = max(0, min(150, int(round(percent))))
        subprocess.Popen(["wpctl", "set-volume", str(target), f"{pct}%"])
        if unmute and pct > 0:
            subprocess.Popen(["wpctl", "set-mute", str(target), "0"])

    def toggle_mute(self, target):
        subprocess.Popen(["wpctl", "set-mute", str(target), "toggle"])


def _style(widget, name):
    widget.get_style_context().add_class(name)
    return widget


def _box(vertical=False, spacing=10, equal=False):
    return Gtk.Box(
        orientation=Gtk.Orientation.VERTICAL if vertical else Gtk.Orientation.HORIZONTAL,
        spacing=spacing,
        homogeneous=equal,
    )


def _label(text="", css="value", align=0, max_chars=36):
    item = _style(Gtk.Label(label=text, xalign=align), css)
    item.set_ellipsize(Pango.EllipsizeMode.END)
    item.set_max_width_chars(max_chars)
    return item


def _select(widget, selected):
    ctx = widget.get_style_context()
    (ctx.add_class if selected else ctx.remove_class)("selected")


def _vol_icon(vol, muted, is_mic=False):
    if is_mic:
        return "󰍭" if muted or vol == 0 else "󰍬"
    if muted or vol == 0:
        return "󰝟"
    if vol < 35:
        return "󰕿"
    if vol < 70:
        return "󰖀"
    return "󰕾"


class SliderRow(Gtk.Box):
    def __init__(self, is_mic=False, on_change=None, on_mute=None, max_val=100):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=5)
        self.is_mic = is_mic
        self.on_change = on_change
        self.on_mute = on_mute
        self._updating = False
        self._dragging = False
        self._debounce_id = None

        top = _box(spacing=8)
        self.title = _label("", "value", max_chars=30)
        self.pct = _label("0%", "accent", align=1, max_chars=8)
        top.pack_start(self.title, True, True, 0)
        top.pack_end(self.pct, False, False, 0)
        self.add(top)

        ctrl = _box(spacing=8)
        self.mute_btn = _style(Gtk.Button(label=_vol_icon(50, False, is_mic)), "icon-btn")
        self.mute_btn.connect("clicked", self._on_mute_clicked)
        ctrl.pack_start(self.mute_btn, False, False, 0)

        adj = Gtk.Adjustment(value=50, lower=0, upper=max_val, step_increment=2, page_increment=5)
        self.scale = Gtk.Scale(orientation=Gtk.Orientation.HORIZONTAL, adjustment=adj)
        self.scale.set_draw_value(False)
        self.scale.set_hexpand(True)
        self.scale.connect("value-changed", self._on_value_changed)
        self.scale.connect("button-press-event", self._on_press)
        self.scale.connect("button-release-event", self._on_release)
        ctrl.pack_start(self.scale, True, True, 0)
        self.add(ctrl)

    def _on_press(self, *_):
        self._dragging = True
        return False

    def _on_release(self, *_):
        self._dragging = False
        self._flush_volume()
        return False

    def _on_mute_clicked(self, _):
        if self.on_mute:
            self.on_mute()

    def _on_value_changed(self, scale):
        if self._updating:
            return
        val = int(round(scale.get_value()))
        self.pct.set_text(f"{val}%")
        self.mute_btn.set_label(_vol_icon(val, False, self.is_mic))
        if self._debounce_id:
            GLib.source_remove(self._debounce_id)
        self._debounce_id = GLib.timeout_add(45, self._flush_volume)

    def _flush_volume(self):
        self._debounce_id = None
        if self.on_change:
            self.on_change(int(round(self.scale.get_value())))
        return False

    def sync(self, title, vol, muted):
        if self.title.get_text() != title:
            self.title.set_text(title)
            self.title.set_tooltip_text(title)
        if self._dragging:
            return
        self._updating = True
        try:
            self.scale.set_value(min(vol, self.scale.get_adjustment().get_upper()))
            self.pct.set_text("Mudo" if muted else f"{vol}%")
            self.mute_btn.set_label(_vol_icon(vol, muted, self.is_mic))
            _select(self.mute_btn, muted)
        finally:
            self._updating = False


class Audio:
    def __init__(self, panel, launch_fn):
        self.pw = PipeWireAudio()
        self.launch = launch_fn
        self.current_tab = "Saída"
        self.sinks_sig = None
        self.sources_sig = None
        self.streams_sig = None
        self.stream_rows = {}

        # Card principal: volume da saída padrão + microfone padrão sempre visíveis
        master = _style(_box(True, 10), "card")
        self.sink_slider = SliderRow(
            is_mic=False,
            on_change=lambda v: self._set_master("@DEFAULT_AUDIO_SINK@", v),
            on_mute=lambda: self._mute_master("@DEFAULT_AUDIO_SINK@"),
        )
        self.source_slider = SliderRow(
            is_mic=True,
            on_change=lambda v: self._set_master("@DEFAULT_AUDIO_SOURCE@", v),
            on_mute=lambda: self._mute_master("@DEFAULT_AUDIO_SOURCE@"),
        )
        master.add(self.sink_slider)
        master.add(Gtk.Separator())
        master.add(self.source_slider)
        panel.add(master)

        # Abas no mesmo estilo do painel de Sistema
        self.tabs = {}
        tab_bar = _box(equal=True, spacing=7)
        for key, label_txt in (("Saída", "󰓃  Saída"), ("Entrada", "󰍬  Entrada"), ("Apps", "󰺢  Apps")):
            btn = _style(Gtk.Button(label=label_txt), "tab")
            btn.connect("clicked", lambda _, k=key: self.show_tab(k))
            tab_bar.add(btn)
            self.tabs[key] = btn
        panel.add(tab_bar)

        # Lista com scroll suave (Saída / Entrada / Apps)
        self.scroll = Gtk.ScrolledWindow()
        self.scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        self.scroll.set_propagate_natural_height(True)
        self.scroll.set_max_content_height(310)
        panel.add(self.scroll)

        self.stack = Gtk.Stack()
        self.stack.set_transition_type(Gtk.StackTransitionType.CROSSFADE)
        self.stack.set_transition_duration(110)
        self.scroll.add(self.stack)

        self.sinks_box = _box(True, 6)
        self.sources_box = _box(True, 6)
        self.streams_box = _box(True, 8)
        self.stack.add_named(self.sinks_box, "Saída")
        self.stack.add_named(self.sources_box, "Entrada")
        self.stack.add_named(self.streams_box, "Apps")

        # Ações rápidas no rodapé (mesmo padrão de Redes/Sistema)
        footer = _box(equal=True, spacing=10)
        for text, argv in (("󰺢  JamesDSP", ("jamesdsp",)), ("󰒓  Mixer completo", ("pavucontrol",))):
            btn = _style(Gtk.Button(label=text), "action")
            btn.connect("clicked", lambda _, a=argv: self.launch(*a))
            footer.add(btn)
        panel.add(footer)

        self.show_tab("Saída")
        self.tick()
        GLib.timeout_add(1200, self.tick)

    def _set_master(self, target, vol):
        self.pw.set_volume(target, vol, unmute=True)
        GLib.timeout_add(150, self._refresh_once)

    def _mute_master(self, target):
        self.pw.toggle_mute(target)
        GLib.timeout_add(150, self._refresh_once)

    def _pick_device(self, node_id):
        self.pw.set_default(node_id)
        GLib.timeout_add(180, self._refresh_once)

    def _refresh_once(self):
        self.tick()
        return False

    def show_tab(self, name):
        self.current_tab = name
        for key, btn in self.tabs.items():
            _select(btn, key == name)
        self.stack.set_visible_child_name(name)

    def _rebuild_devices(self, container, items, is_mic=False):
        for child in container.get_children():
            child.destroy()
        if not items:
            empty = _style(_box(True, 4), "card")
            empty.add(_label("Nenhum dispositivo encontrado", "subtle", align=0.5))
            container.add(empty)
            container.show_all()
            return

        for dev in items:
            btn = _style(Gtk.Button(), "device")
            _select(btn, dev["default"])
            btn.connect("clicked", lambda _, nid=dev["id"]: self._pick_device(nid))
            row = _box(spacing=8)
            icon = _vol_icon(dev["vol"], dev["mute"], is_mic)
            name = _label(f"{icon}  {dev['title']}", "value", max_chars=26)
            row.pack_start(name, True, True, 0)
            status_txt = "● Ativo" if dev["default"] else dev["badge"]
            row.add(_label(status_txt, "accent" if dev["default"] else "subtle", align=1, max_chars=12))
            vol_txt = "Mudo" if dev["mute"] else f"{dev['vol']}%"
            row.add(_label(vol_txt, "subtle", align=1, max_chars=6))
            btn.set_tooltip_text(f"{dev['full_desc']}\nClique para definir como padrão")
            btn.add(row)
            container.add(btn)
        container.show_all()

    def _sync_streams(self, streams):
        ids = [s["id"] for s in streams]
        if ids != self.streams_sig:
            self.streams_sig = ids
            self.stream_rows.clear()
            for child in self.streams_box.get_children():
                child.destroy()
            if not streams:
                empty = _style(_box(True, 4), "card")
                empty.add(_label("Nenhum app reproduzindo áudio no momento", "subtle", align=0.5))
                self.streams_box.add(empty)
                self.streams_box.show_all()
                return
            for st in streams:
                card = _style(_box(True, 4), "card")
                nid = st["id"]
                srow = SliderRow(
                    is_mic=False,
                    on_change=lambda v, i=nid: self.pw.set_volume(i, v, unmute=True),
                    on_mute=lambda i=nid: (self.pw.toggle_mute(i), GLib.timeout_add(150, self._refresh_once)),
                )
                card.add(srow)
                self.streams_box.add(card)
                self.stream_rows[nid] = srow
            self.streams_box.show_all()

        for st in streams:
            srow = self.stream_rows.get(st["id"])
            if srow:
                prefix = "● " if st["active"] else "○ "
                srow.sync(prefix + st["title"], st["vol"], st["mute"])

    def tick(self):
        snap = self.pw.snapshot()
        dsink = snap["default_sink"]
        if dsink:
            self.sink_slider.sync(f"Saída · {dsink['title']}", dsink["vol"], dsink["mute"])
        else:
            self.sink_slider.sync("Saída · Sem dispositivo", 0, True)

        dsrc = snap["default_source"]
        if dsrc:
            self.source_slider.sync(f"Microfone · {dsrc['title']}", dsrc["vol"], dsrc["mute"])
        else:
            self.source_slider.sync("Microfone · Sem dispositivo", 0, True)

        sinks_sig = [(d["id"], d["default"], d["vol"], d["mute"]) for d in snap["sinks"]]
        if sinks_sig != self.sinks_sig:
            self.sinks_sig = sinks_sig
            self._rebuild_devices(self.sinks_box, snap["sinks"], is_mic=False)

        sources_sig = [(d["id"], d["default"], d["vol"], d["mute"]) for d in snap["sources"]]
        if sources_sig != self.sources_sig:
            self.sources_sig = sources_sig
            self._rebuild_devices(self.sources_box, snap["sources"], is_mic=True)

        streams = snap["streams"]
        count = len(streams)
        self.tabs["Apps"].set_label(f"󰺢  Apps ({count})" if count else "󰺢  Apps")
        self._sync_streams(streams)
        return True
