"""Amostras locais, coletadas somente enquanto o painel está aberto."""
from pathlib import Path
from time import monotonic

import psutil


def read(path, default=""):
    try:
        return path.read_text().strip()
    except OSError:
        return default


def number(path):
    try:
        return int(read(path))
    except ValueError:
        return None


def unit(value, suffix, scale=1, digits=0):
    if value is None:
        return "—"
    return f"{value / scale:.{digits}f} {suffix}".replace(".", ",")


def gib(value):
    return unit(value, "GiB", 1024**3, 1)


def speed(value):
    if value is None:
        return "—"
    if value >= 1024**2:
        return unit(value, "MiB/s", 1024**2, 1)
    return unit(value, "KiB/s", 1024, 1)


class Rates:
    def __init__(self):
        self.previous = {}

    def sample(self, key, incoming, outgoing):
        now = monotonic()
        prev = self.previous.get(key)
        self.previous[key] = (now, incoming, outgoing)
        if not prev:
            return "—", "—"
        dt = max(now - prev[0], 0.001)
        return tuple(speed(max(0, n - p) / dt) for n, p in zip((incoming, outgoing), prev[1:]))


def volumes():
    # Em Btrfs, / e /nix/store podem apontar para o mesmo dispositivo.
    seen = set()
    for part in sorted(psutil.disk_partitions(), key=lambda p: len(p.mountpoint)):
        if part.device in seen or part.mountpoint == "/boot":
            continue
        block = Path("/sys/class/block") / Path(part.device).resolve().name
        if not block.exists():
            continue
        seen.add(part.device)
        disk = block.resolve().parent if (block / "partition").exists() else block
        kind = {"0": "SSD", "1": "HD"}.get(read(disk / "queue/rotational"), "Disco")
        yield part.mountpoint, disk.name, kind, read(disk / "device/model", disk.name)


class System:
    def __init__(self):
        self.cpu = next((line.split(":", 1)[1].strip() for line in
                         read(Path("/proc/cpuinfo")).splitlines() if line.startswith("model name")), "CPU")
        self.sensor = next((p.parent / "temp1_input" for p in Path("/sys/class/hwmon").glob("*/name")
                            if read(p) in ("k10temp", "coretemp")), None)
        self.gpu = next((p.parent for p in Path("/sys/class/drm").glob("card*/device/gpu_busy_percent")), None)
        self.hw = next(self.gpu.glob("hwmon/*"), None) if self.gpu else None
        self.rates = Rates()
        self.disks = list(volumes())
        psutil.cpu_percent(percpu=True)
        self.first = True

    def sample(self):
        cores = psutil.cpu_percent(percpu=True)
        usage = None if self.first or not cores else sum(cores) / len(cores)
        self.first = False
        freq = psutil.cpu_freq(percpu=True)
        temp = number(self.sensor) if self.sensor else None
        cpu = (usage, self.cpu.replace(" Processor", ""), [
            ("Temperatura", unit(temp, "°C", 1000)),
            ("Maior frequência", unit(max((f.current for f in freq), default=None), "GHz", 1000, 2)),
            ("Núcleos / threads", f"{psutil.cpu_count(logical=False)} / {psutil.cpu_count()}"),
            ("Processos", str(len(psutil.pids()))),
        ])
        gpu = self.graphics()
        m, swap = psutil.virtual_memory(), psutil.swap_memory()
        ram = (m.percent, f"Memória  ·  {gib(m.total)}", [
            ("Em uso", gib(m.total - m.available)), ("Disponível", gib(m.available)),
            ("Cache", gib(m.cached)), ("Swap", f"{gib(swap.used)} / {gib(swap.total)}"),
        ])
        return {"CPU": cpu, "GPU": gpu, "RAM": ram, "Discos": self.storage()}

    def graphics(self):
        if not self.gpu:
            return None, "GPU sem telemetria disponível", []
        def sensor(name):
            return number(self.hw / name) if self.hw else None

        name = "AMD Radeon RX 7600" if read(self.gpu / "device") == "0x7480" else "GPU AMD"
        used = number(self.gpu / "mem_info_vram_used")
        total = number(self.gpu / "mem_info_vram_total")
        return number(self.gpu / "gpu_busy_percent"), name, [
            ("Temperatura / hotspot", f"{unit(sensor('temp1_input'), '°C', 1000)} / {unit(sensor('temp2_input'), '°C', 1000)}"),
            ("VRAM", f"{gib(used)} / {gib(total)}"),
            ("Frequência", unit(sensor("freq1_input"), "MHz", 10**6)),
            ("Potência", unit(sensor("power1_average"), "W", 10**6, 1)),
            ("Ventoinha", unit(sensor("fan1_input"), "RPM")),
        ]

    def storage(self):
        io = psutil.disk_io_counters(perdisk=True) or {}
        rows = []
        root = None
        for mount, dev, kind, model in self.disks:
            if not Path(mount).is_mount():
                continue
            try:
                usage = psutil.disk_usage(mount)
            except OSError:
                continue
            if mount == "/":
                root = usage.percent
            rows.append((f"{kind}  ·  {mount}", f"{usage.percent:.0f}%  ·  {gib(usage.free)} livres"))
            rows.append((model, gib(usage.total)))
            if dev in io:
                r, w = self.rates.sample(dev, io[dev].read_bytes, io[dev].write_bytes)
                rows.append(("Leitura / escrita", f"{r}  /  {w}"))
        return root, "Ocupação do sistema  ·  /", rows
