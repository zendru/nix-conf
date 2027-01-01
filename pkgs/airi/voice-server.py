"""Servidor HTTP local OpenAI-compatível (TTS Kokoro + STT Whisper Vulkan RX 5500 XT)."""
from email.parser import BytesParser
from email.policy import default
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import atexit
import importlib.util
import json
import os
import secrets
import signal
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
import uuid

root = Path(os.environ.get("AIRI_VOICE_DIR", str(Path.home() / ".local/share/airi-voice")))
key = (root / "token").read_text().strip()
WHISPER_PORT = int(os.environ.get("AIRI_WHISPER_PORT", "17867"))
WHISPER_SERVER_BIN = os.environ.get("AIRI_WHISPER_SERVER", "whisper-server")

# Pré-carrega o motor Kokoro no start para a primeira fala não ter latência.
_kokoro_path = Path(__file__).resolve().parent / "voice-kokoro.py"
_spec = importlib.util.spec_from_file_location("voice_kokoro", _kokoro_path)
assert _spec and _spec.loader
_kokoro = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_kokoro)
speak = _kokoro.speak
available_voices = _kokoro.available_voices


def run(*cmd, data=b""):
    return subprocess.run(
        cmd,
        input=data,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        check=True,
        timeout=60,
    ).stdout


class WhisperVulkanDaemon:
    """Mantém o whisper-server residente na RX 5500 XT (Vulkan) para STT instantâneo."""

    def __init__(self):
        self._lock = threading.Lock()
        self._proc = None

    def _model_path(self):
        preferred = os.environ.get("AIRI_WHISPER_MODEL", "ggml-large-v3-turbo-q5_0.bin")
        for candidate in (preferred, "ggml-large-v3-turbo-q5_0.bin", "ggml-small-q5_1.bin", "ggml-base.bin"):
            p = root / candidate
            if p.exists():
                return p
        return root / preferred

    def stop(self):
        with self._lock:
            proc = self._proc
            self._proc = None
            if proc is not None and proc.poll() is None:
                try:
                    proc.terminate()
                    proc.wait(timeout=4)
                except Exception:
                    try:
                        proc.kill()
                    except Exception:
                        pass

    def ensure_started(self):
        with self._lock:
            if self._proc is not None and self._proc.poll() is None:
                return True
            model_path = self._model_path()
            if not model_path.exists():
                return False
            cmd = [
                WHISPER_SERVER_BIN,
                "--host", "127.0.0.1",
                "--port", str(WHISPER_PORT),
                "-m", str(model_path),
                "-l", "pt",
                "-t", "4",
                "-nt",
                "-sns",
            ]
            sys.stderr.write(f"[airi-voice] Iniciando whisper-server Vulkan (RX 5500 XT): {' '.join(cmd)}\n")
            sys.stderr.flush()
            self._proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=sys.stderr)
            deadline = time.monotonic() + 25.0
            while time.monotonic() < deadline:
                if self._proc.poll() is not None:
                    self._proc = None
                    return False
                try:
                    with urllib.request.urlopen(f"http://127.0.0.1:{WHISPER_PORT}/", timeout=1) as resp:
                        if resp.status < 500:
                            sys.stderr.write("[airi-voice] whisper-server Vulkan pronto!\n")
                            sys.stderr.flush()
                            return True
                except Exception:
                    pass
                time.sleep(0.25)
            return False

    def transcribe(self, wav_bytes: bytes) -> str:
        prompt_pt = os.environ.get(
            "AIRI_WHISPER_PROMPT",
            "Conversa em português brasileiro com o IU e a Iru (AIRI). Termos frequentes: "
            "Minecraft, crafting table, mesa de craft, picareta, ZapFast, WhatsApp, Equibop, Discord, "
            "Keila, Efraim, Irapuan, Waybar, Dolphin, Kitty, Chrome, YouTube, Steam, Umbriel, Antigravity.",
        )
        if self.ensure_started():
            boundary = f"----AiriWhisper{uuid.uuid4().hex}"
            body = (
                f"--{boundary}\r\n"
                f'Content-Disposition: form-data; name="file"; filename="voice.wav"\r\n'
                f"Content-Type: audio/wav\r\n\r\n"
            ).encode() + wav_bytes + (
                f"\r\n--{boundary}\r\n"
                f'Content-Disposition: form-data; name="response_format"\r\n\r\njson\r\n'
                f"--{boundary}\r\n"
                f'Content-Disposition: form-data; name="temperature"\r\n\r\n0.0\r\n'
                f"--{boundary}\r\n"
                f'Content-Disposition: form-data; name="prompt"\r\n\r\n{prompt_pt}\r\n'
                f"--{boundary}--\r\n"
            ).encode("utf-8")
            req = urllib.request.Request(
                f"http://127.0.0.1:{WHISPER_PORT}/inference",
                data=body,
                headers={"Content-Type": f"multipart/form-data; boundary={boundary}"},
                method="POST",
            )
            try:
                with urllib.request.urlopen(req, timeout=30) as resp:
                    data = json.loads(resp.read().decode("utf-8", errors="replace"))
                return (data.get("text") or "").strip()
            except Exception as exc:
                sys.stderr.write(f"[airi-voice] Fallback whisper-cli após erro no server: {exc}\n")
                sys.stderr.flush()

        # Fallback: whisper-cli
        runtime_dir = os.environ.get("XDG_RUNTIME_DIR") or None
        with tempfile.TemporaryDirectory(dir=runtime_dir) as tmp:
            wav_path = Path(tmp) / "voice.wav"
            wav_path.write_bytes(wav_bytes)
            out = run(
                "whisper-cli",
                "-m", str(self._model_path()),
                "-l", "pt",
                "-t", "4",
                "-nt",
                "-np",
                "-f", str(wav_path),
            )
            return out.decode(errors="ignore").strip()


WHISPER = WhisperVulkanDaemon()


class Audio(BaseHTTPRequestHandler):
    def reply(self, value, status=200):
        audio = isinstance(value, bytes)
        body = value if audio else json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", "audio/wav" if audio else "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Authorization,Content-Type")
        self.send_header("Access-Control-Allow-Methods", "GET,POST,OPTIONS")
        self.end_headers()
        self.wfile.write(body)

    def do_OPTIONS(self):
        self.reply({})

    def do_GET(self):
        if self.path.rstrip("/") == "/v1/audio/voices":
            return self.reply({"voices": available_voices()})
        self.reply(
            {
                "object": "list",
                "data": [
                    {"id": n, "object": "model", "owned_by": "local"}
                    for n in ("piper-pt-br", "kokoro", "whisper-1")
                ],
            }
        )

    def do_POST(self):
        if self.path == "/warmup":
            threading.Thread(target=WHISPER.ensure_started, daemon=True).start()
            return self.reply({"ok": True, "warming": True})
        if self.path == "/unload":
            WHISPER.stop()
            return self.reply({"ok": True, "loaded": False})
        if not secrets.compare_digest(
            self.headers.get("Authorization", ""), "Bearer " + key
        ):
            return self.reply({}, 401)
        try:
            size = int(self.headers.get("Content-Length", 0))
            if not 0 < size <= 16000000:
                return self.reply({}, 413)
            raw = self.rfile.read(size)
            runtime_dir = os.environ.get("XDG_RUNTIME_DIR") or None
            with tempfile.TemporaryDirectory(dir=runtime_dir) as tmp:
                wav = tmp + "/voice.wav"
                if self.path == "/v1/audio/speech":
                    body = json.loads(raw)
                    text = body["input"][:4000].replace("\n", " ")
                    voice = body.get("voice")
                    run(
                        "ffmpeg",
                        "-i",
                        "pipe:0",
                        "-af",
                        _kokoro.speech_filter(voice),
                        wav,
                        data=speak(text, voice=voice),
                    )
                    return self.reply(Path(wav).read_bytes())
                if self.path != "/v1/audio/transcriptions":
                    return self.reply({}, 404)
                header = (
                    "Content-Type: " + self.headers["Content-Type"] + "\r\n\r\n"
                ).encode()
                parts = BytesParser(policy=default).parsebytes(header + raw).iter_parts()
                data = next(
                    p.get_payload(decode=True)
                    for p in parts
                    if p.get_param("name", header="content-disposition") == "file"
                )
                run(
                    "ffmpeg",
                    "-protocol_whitelist",
                    "pipe",
                    "-i",
                    "pipe:0",
                    "-vn",
                    "-ar",
                    "16000",
                    "-ac",
                    "1",
                    "-t",
                    "120",
                    wav,
                    data=data,
                )
                text = WHISPER.transcribe(Path(wav).read_bytes())
                return self.reply({"text": text})
        except Exception as err:
            return self.reply({"error": str(err)}, 500)


if __name__ == "__main__":
    atexit.register(WHISPER.stop)

    def _stop(_sig, _frame):
        WHISPER.stop()
        sys.exit(0)

    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)

    # Pré-aquece o whisper-server na RX 5500 XT em segundo plano no start.
    threading.Thread(target=WHISPER.ensure_started, daemon=True).start()

    ThreadingHTTPServer(("127.0.0.1", 17864), Audio).serve_forever()
