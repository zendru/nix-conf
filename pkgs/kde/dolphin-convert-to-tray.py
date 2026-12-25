#!/usr/bin/env python3
"""Mostra o progresso de conversão na bandeja do KDE via org.kde.JobViewServer.

Uso: dolphin-convert-to-tray <arquivo-de-progresso-do-ffmpeg> [título]
Lê comandos pelo stdin:
  file <índice> <total> <duração-em-segundos> <rótulo>
  done [mensagem-de-erro]
"""
import select
import sys
import time


def fmt_time(seconds):
    seconds = max(0, int(round(seconds)))
    h, rem = divmod(seconds, 3600)
    m, s = divmod(rem, 60)
    return f"{h}:{m:02d}:{s:02d}" if h else f"{m}:{s:02d}"


def main():
    progress_path = sys.argv[1] if len(sys.argv) > 1 else ""
    app_name = sys.argv[2] if len(sys.argv) > 2 and sys.argv[2] else "Convert to"

    try:
        sys.stdin.reconfigure(errors="replace")
    except Exception:
        pass

    try:
        import dbus

        bus = dbus.SessionBus()
        msg = dbus.lowlevel.MethodCallMessage(
            "org.kde.JobViewServer",
            "/JobViewServer",
            "org.kde.JobViewServer",
            "requestView",
        )
        msg.append(app_name, signature="s")
        msg.append("document-export", signature="s")
        msg.append(dbus.Int32(0), signature="i")  # sem botão de cancelar
        reply = bus.send_message_with_reply_and_block(msg, 4000)
        path = reply.get_args_list()[0]
    except Exception:
        return

    def call(method, signature="", args=()):
        try:
            m = dbus.lowlevel.MethodCallMessage(
                "org.kde.JobViewServer", str(path), "org.kde.JobViewV2", method
            )
            if signature:
                m.append(*args, signature=signature)
            bus.send_message(m)
        except Exception:
            pass

    def read_progress():
        if not progress_path:
            return None
        try:
            with open(progress_path, "r", errors="replace") as fh:
                data = fh.read()
        except OSError:
            return None
        val = None
        for row in data.splitlines():
            if row.startswith("out_time_us=") or row.startswith("out_time_ms="):
                try:
                    v = int(row.split("=", 1)[1]) / 1_000_000.0
                except ValueError:
                    continue
                if v >= 0:
                    val = v
        return val

    start = time.monotonic()
    file_start = start
    index = 0
    total = 1
    duration = 0.0
    label = "Converting"
    out_time = 0.0
    last_pct = -1
    last_info = ""
    last_elapsed = -1
    finished = False

    call("setTotalAmount", "ts", (100, "percent"))
    call("setProcessedAmount", "ts", (0, "percent"))
    call("setPercent", "u", (0,))
    call("setElapsedTime", "t", (0,))

    def emit():
        nonlocal last_pct, last_info, last_elapsed
        now = time.monotonic()
        elapsed = int(now - start)
        base = (index - 1) if index > 0 else 0
        pct = last_pct if last_pct >= 0 else 0
        eta = ""
        if duration > 0 and out_time > 0:
            frac = min(1.0, max(0.0, out_time / duration))
            pct = min(99, int(((base + frac) / max(1, total)) * 100))
            file_elapsed = now - file_start
            if 0.01 <= frac < 1.0 and file_elapsed > 0:
                eta = " • ETA " + fmt_time(file_elapsed * (1.0 - frac) / frac)
            elif frac >= 1.0:
                pct = min(99, int(((base + 1.0) / max(1, total)) * 100))
        elif total > 1 and index > 0:
            pct = int((base * 100) / total)

        info = f"{label} ({index}/{total})" if index > 0 else label
        if duration > 0 and out_time > 0:
            info += f" • {pct}%{eta}"

        if elapsed != last_elapsed:
            call("setElapsedTime", "t", (elapsed,))
            last_elapsed = elapsed
        if pct != last_pct:
            call("setProcessedAmount", "ts", (pct, "percent"))
            call("setPercent", "u", (pct,))
            last_pct = pct
        if info != last_info:
            call("setInfoMessage", "s", (info,))
            last_info = info

    stdin_fd = sys.stdin.fileno()
    try:
        while not finished:
            ready, _, _ = select.select([stdin_fd], [], [], 0.2)
            if ready:
                line = sys.stdin.readline()
                if not line:
                    break
                line = line.rstrip("\n")
                if line.startswith("file "):
                    parts = line.split(" ", 4)
                    if len(parts) == 5:
                        try:
                            index = int(parts[1])
                            total = max(1, int(parts[2]))
                            duration = float(parts[3])
                        except ValueError:
                            duration = 0.0
                        label = parts[4] or "Converting"
                        file_start = time.monotonic()
                        out_time = 0.0
                        last_pct = -1
                        last_info = ""
                        last_elapsed = -1
                        emit()
                elif line == "done" or line.startswith("done "):
                    error = line[5:] if line.startswith("done ") else ""
                    if error:
                        call("setError", "u", (1,))
                    call("terminate", "s", (error,))
                    finished = True
                    break

            if duration > 0:
                val = read_progress()
                if val is not None and val > out_time:
                    out_time = val
            emit()
    finally:
        if not finished:
            call("terminate", "s", ("",))


if __name__ == "__main__":
    main()
