#!/usr/bin/env python3
"""Servidor local de visão e chat (Qwen3-VL-4B via llama-server Vulkan).

- Mantém o modelo quente na RX 5500 XT enquanto a AIRI estiver aberta.
- Descarrega o modelo depois que a AIRI fecha e o servidor fica ocioso.
- Captura de tela é feita pelo cliente apenas quando precisa conferir algo.
"""
import atexit
import json
import os
import signal
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HOST = os.environ.get("AIRI_VISION_HOST", "127.0.0.1")
PORT = int(os.environ.get("AIRI_VISION_PORT", "17865"))
LLAMA_PORT = int(os.environ.get("AIRI_VISION_LLAMA_PORT", "17866"))
IDLE_SECONDS = int(os.environ.get("AIRI_VISION_IDLE_SECONDS", "300"))
CTX_SIZE = str(os.environ.get("AIRI_VISION_CTX", "40960"))
THREADS = str(os.environ.get("AIRI_VISION_THREADS", "4"))

VISION_DIR = Path(
    os.environ.get(
        "AIRI_VISION_DIR",
        os.path.join(
            os.environ.get("XDG_DATA_HOME", os.path.expanduser("~/.local/share")),
            "airi-vision",
        ),
    )
)
MODEL_PATH = VISION_DIR / "model.gguf"
MMPROJ_PATH = VISION_DIR / "mmproj.gguf"
LLAMA_SERVER_BIN = os.environ.get("AIRI_LLAMA_SERVER", "llama-server")

SYSTEM_PROMPT = (
    "Você é o módulo visual de uma assistente de desktop Linux (Umbriel/Wayland). "
    "Responda em no máximo 4 frases curtas e diretas em português brasileiro descrevendo o que está visível na tela: "
    "programas/janelas abertos, sites, vídeos, jogos, imagens, personagens, papéis de parede e "
    "textos legíveis relevantes. Se houver dois monitores lado a lado, mencione o que está no "
    "monitor esquerdo e no direito. Não invente detalhes que não estejam claramente visíveis."
)


def _is_airi_running():
    try:
        for entry in os.scandir("/proc"):
            if not entry.name.isdigit():
                continue
            try:
                if Path(entry.path, "comm").read_text(encoding="utf-8", errors="ignore").strip() == "airi":
                    return True
            except OSError:
                continue
    except OSError:
        pass
    return False


class LlamaVisionManager:
    def __init__(self):
        self._lock = threading.Lock()
        self._proc = None
        self._last_used = 0.0

    def is_loaded(self):
        return self._proc is not None and self._proc.poll() is None

    def _stop_locked(self):
        proc = self._proc
        self._proc = None
        if proc is None or proc.poll() is not None:
            return
        try:
            proc.terminate()
            proc.wait(timeout=6)
        except Exception:
            try:
                proc.kill()
                proc.wait(timeout=3)
            except Exception:
                pass
        sys.stderr.write("[airi-vision] llama-server descarregado (VRAM liberada).\n")
        sys.stderr.flush()

    def unload(self):
        with self._lock:
            self._stop_locked()

    def warmup(self):
        with self._lock:
            self._ensure_started_locked()

    def check_idle(self):
        with self._lock:
            if _is_airi_running():
                self._ensure_started_locked()
                self._last_used = time.monotonic()
            elif self.is_loaded() and (time.monotonic() - self._last_used) >= IDLE_SECONDS:
                self._stop_locked()

    def _ensure_started_locked(self):
        if not MODEL_PATH.is_file() or not MMPROJ_PATH.is_file():
            raise RuntimeError(
                f"Modelos de visão ausentes em {VISION_DIR} (esperado model.gguf e mmproj.gguf)."
            )
        if self.is_loaded():
            return

        cmd = [
            LLAMA_SERVER_BIN,
            "-m", str(MODEL_PATH),
            "--mmproj", str(MMPROJ_PATH),
            "--host", "127.0.0.1",
            "--port", str(LLAMA_PORT),
            "--n-gpu-layers", "99",
            "--ctx-size", CTX_SIZE,
            "--flash-attn", "on",
            "--cache-type-k", "q4_0",
            "--cache-type-v", "q4_0",
            "--jinja",
            "--threads", THREADS,
            "--parallel", "1",
            "--no-webui",
        ]
        sys.stderr.write(f"[airi-vision] Iniciando llama-server (Vulkan RX 5500 XT): {' '.join(cmd)}\n")
        sys.stderr.flush()
        self._proc = subprocess.Popen(
            cmd,
            stdout=subprocess.DEVNULL,
            stderr=sys.stderr,
        )

        deadline = time.monotonic() + 45.0
        health_url = f"http://127.0.0.1:{LLAMA_PORT}/health"
        while time.monotonic() < deadline:
            if self._proc.poll() is not None:
                code = self._proc.returncode
                self._proc = None
                raise RuntimeError(f"llama-server encerrou durante a carga (código {code}).")
            try:
                with urllib.request.urlopen(health_url, timeout=2) as resp:
                    if resp.status == 200:
                        self._last_used = time.monotonic()
                        sys.stderr.write("[airi-vision] llama-server pronto!\n")
                        sys.stderr.flush()
                        return
            except Exception:
                pass
            time.sleep(0.35)

        self._stop_locked()
        raise RuntimeError("Timeout aguardando o llama-server carregar o modelo de visão.")

    def describe(self, image_b64, mime="image/jpeg", prompt=""):
        t0 = time.monotonic()
        user_text = (
            f"Foco do usuário: {prompt.strip()}\n"
            "Descreva de forma direta o que está visível na imagem."
            if prompt and prompt.strip()
            else "Descreva de forma direta o que está visível nesta captura de tela."
        )
        payload = {
            "model": "qwen3-vl-4b",
            "temperature": 0.2,
            "top_p": 0.85,
            "max_tokens": 220,
            "messages": [
                {"role": "system", "content": SYSTEM_PROMPT},
                {
                    "role": "user",
                    "content": [
                        {
                            "type": "image_url",
                            "image_url": {"url": f"data:{mime};base64,{image_b64}"},
                        },
                        {"type": "text", "text": user_text},
                    ],
                },
            ],
        }
        body = json.dumps(payload).encode("utf-8")

        with self._lock:
            self._ensure_started_locked()
            self._last_used = time.monotonic()
            req = urllib.request.Request(
                f"http://127.0.0.1:{LLAMA_PORT}/v1/chat/completions",
                data=body,
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            try:
                with urllib.request.urlopen(req, timeout=60) as resp:
                    data = json.loads(resp.read().decode("utf-8", errors="replace"))
            except urllib.error.HTTPError as exc:
                err_body = exc.read().decode("utf-8", errors="replace")[:400]
                raise RuntimeError(f"Erro HTTP {exc.code} do llama-server: {err_body}") from exc
            finally:
                self._last_used = time.monotonic()

        choices = data.get("choices") or []
        content = ""
        if choices:
            msg = choices[0].get("message") or {}
            content = (msg.get("content") or msg.get("reasoning_content") or "").strip()
        elapsed_ms = int((time.monotonic() - t0) * 1000)
        return content, elapsed_ms


MANAGER = LlamaVisionManager()


def _watchdog():
    while True:
        try:
            MANAGER.check_idle()
        except Exception as exc:
            sys.stderr.write(f"[airi-vision] Falha ao manter o modelo disponível: {exc}\n")
        time.sleep(5)


class VisionHandler(BaseHTTPRequestHandler):
    def _send_json(self, code, obj):
        raw = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def _warmup_bg(self):
        try:
            MANAGER.warmup()
        except Exception as exc:
            sys.stderr.write(f"[airi-vision] Erro em /warmup: {exc}\n")
            sys.stderr.flush()

    def do_GET(self):
        if self.path == "/health":
            self._send_json(
                200,
                {
                    "ok": True,
                    "loaded": MANAGER.is_loaded(),
                    "model_present": MODEL_PATH.is_file() and MMPROJ_PATH.is_file(),
                    "idle_timeout_seconds": IDLE_SECONDS,
                },
            )
            return
        self._send_json(404, {"error": "not found"})

    def do_POST(self):
        if self.path == "/warmup":
            threading.Thread(target=self._warmup_bg, daemon=True).start()
            self._send_json(200, {"ok": True, "warming": True})
            return

        if self.path == "/unload":
            if _is_airi_running():
                self._send_json(200, {"ok": True, "loaded": MANAGER.is_loaded(), "kept_for_airi": True})
                return
            MANAGER.unload()
            self._send_json(200, {"ok": True, "loaded": False})
            return

        if self.path != "/describe":
            self._send_json(404, {"error": "not found"})
            return

        try:
            length = int(self.headers.get("Content-Length", "0"))
            if length <= 0 or length > 20 * 1024 * 1024:
                self._send_json(400, {"error": "invalid payload size"})
                return
            req = json.loads(self.rfile.read(length).decode("utf-8"))
            image_b64 = req.get("image_b64") or ""
            mime = req.get("mime") or "image/jpeg"
            prompt = req.get("prompt") or ""
            if not image_b64:
                self._send_json(400, {"error": "missing image_b64"})
                return
            description, elapsed_ms = MANAGER.describe(image_b64, mime=mime, prompt=prompt)
            self._send_json(
                200,
                {"ok": True, "description": description, "elapsed_ms": elapsed_ms},
            )
        except Exception as exc:
            sys.stderr.write(f"[airi-vision] Erro em /describe: {exc}\n")
            sys.stderr.flush()
            self._send_json(500, {"ok": False, "error": str(exc)})


def main():
    atexit.register(MANAGER.unload)

    def _handle_signal(_signum, _frame):
        MANAGER.unload()
        sys.exit(0)

    signal.signal(signal.SIGTERM, _handle_signal)
    signal.signal(signal.SIGINT, _handle_signal)

    t = threading.Thread(target=_watchdog, daemon=True)
    t.start()

    server = ThreadingHTTPServer((HOST, PORT), VisionHandler)
    sys.stderr.write(f"[airi-vision] Pronto em http://{HOST}:{PORT} (idle unload: {IDLE_SECONDS}s)\n")
    sys.stderr.flush()
    server.serve_forever()


if __name__ == "__main__":
    main()
