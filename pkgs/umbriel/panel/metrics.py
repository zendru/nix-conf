"""Amostras locais, coletadas somente enquanto o painel está aberto."""
from collections import defaultdict
from os import getuid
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


class Graphics:
    def __init__(self):
        self.devices = {}
        for path in sorted(Path("/sys/class/drm").glob("card[0-9]*/device/gpu_busy_percent")):
            device = path.parent.resolve()
            name = {
                "0x7340": "AMD Radeon RX 5500 XT",
                "0x7480": "AMD Radeon RX 7600",
            }.get(read(device / "device"), f"GPU {device.name}")
            self.devices[device.name] = (device, name, next(device.glob("hwmon/*"), None))
        self.previous = {}
        self.last_sample = None

    def usage(self):
        return {key: number(device / "gpu_busy_percent")
                for key, (device, _, _) in self.devices.items()}

    def processes(self):
        if not self.devices:
            return {}
        now = monotonic()
        elapsed = now - self.last_sample if self.last_sample is not None else None
        clients = {}
        totals = defaultdict(lambda: [0, 0])
        for process in psutil.process_iter(["uids"]):
            if process.info["uids"] is None or process.info["uids"].real != getuid():
                continue
            proc = Path("/proc") / str(process.pid)
            for fd in (proc / "fdinfo").glob("*"):
                fields = dict(line.split(":\t", 1) for line in read(fd).splitlines() if ":\t" in line)
                device, client = fields.get("drm-pdev"), fields.get("drm-client-id")
                if device not in self.devices or client is None or (device, client) in clients:
                    continue
                engines = {key: int(value.split()[0]) for key, value in fields.items()
                           if key.startswith("drm-engine-") and value.endswith(" ns")
                           and value.split()[0].isdigit()}
                previous = self.previous.get((device, client), {})
                clients[device, client] = engines
                # Usa o motor mais ocupado para não somar motores que rodam em paralelo.
                delta = max((value - previous[key] for key, value in engines.items() if key in previous), default=0)
                memory = fields.get("drm-resident-vram", fields.get("drm-memory-vram", "0 KiB")).split()
                busy, vram = totals[device, process.pid]
                if len(memory) == 2 and memory[0].isdigit() and memory[1] == "KiB":
                    vram += int(memory[0]) * 1024
                totals[device, process.pid] = (busy + max(0, delta), vram)
        self.previous, self.last_sample = clients, now

        rows = defaultdict(list)
        for (device, pid), (busy, vram) in totals.items():
            if busy or vram:
                name = read(Path("/proc") / str(pid) / "comm", str(pid)).removeprefix(".")
                usage = f"{min(100, busy / (elapsed * 1e7)):.1f}% · " if elapsed else ""
                rows[device].append((busy, vram, (f"{name} [{pid}]", usage + unit(vram, "MiB", 1024**2))))
        return {device: [row for _, _, row in sorted(items, reverse=True)[:3]]
                for device, items in rows.items()}

    def details(self, key, processes):
        device, name, hw = self.devices[key]
        used = number(device / "mem_info_vram_used")
        total = number(device / "mem_info_vram_total")

        def sensor(name):
            return number(hw / name) if hw else None

        return name, [
            ("VRAM", f"{unit(used, 'MiB', 1024**2)} / {gib(total)}"),
            ("Temperatura / hotspot", f"{unit(sensor('temp1_input'), '°C', 1000)} / {unit(sensor('temp2_input'), '°C', 1000)}"),
            ("Frequência / potência", f"{unit(sensor('freq1_input'), 'MHz', 10**6)} / {unit(sensor('power1_average'), 'W', 10**6, 1)}"),
            ("Ventoinha", unit(sensor("fan1_input"), "RPM")),
            *(processes or [("Apps nesta GPU", "Sem atividade detectada")]),
        ]


class System:
    def __init__(self):
        self.cpu = next((line.split(":", 1)[1].strip() for line in
                         read(Path("/proc/cpuinfo")).splitlines() if line.startswith("model name")), "CPU")
        self.sensor = next((p.parent / "temp1_input" for p in Path("/sys/class/hwmon").glob("*/name")
                            if read(p) in ("k10temp", "coretemp")), None)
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
        m, swap = psutil.virtual_memory(), psutil.swap_memory()
        ram = (m.percent, f"Memória  ·  {gib(m.total)}", [
            ("Em uso", gib(m.total - m.available)), ("Disponível", gib(m.available)),
            ("Cache", gib(m.cached)), ("Swap", f"{gib(swap.used)} / {gib(swap.total)}"),
        ])
        return {"CPU": cpu, "RAM": ram, "Discos": self.storage()}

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
