"""Motor Kokoro ONNX (PT-BR Dora + 4 vozes JP) para a voz local da AIRI."""
from pathlib import Path
import io
import json
import os
import re
import textwrap
import threading
import wave

import numpy as np
import onnxruntime as ort
import pyopenjtalk
from phonemizer.backend import EspeakBackend

root = Path(os.environ.get("AIRI_VOICE_DIR", str(Path.home() / ".local/share/airi-voice")))
espeak_lib = os.environ.get("AIRI_ESPEAK_LIB")
if espeak_lib:
    EspeakBackend.set_library(espeak_lib)
elif (root / "espeak/lib/libespeak-ng.so").exists():
    EspeakBackend.set_library(str(root / "espeak/lib/libespeak-ng.so"))

br = EspeakBackend("pt-br", preserve_punctuation=True, with_stress=True)
vocab = json.loads((root / "kokoro.json").read_text())["vocab"]
styles = np.fromfile(root / "pf_dora.bin", dtype=np.float32).reshape(-1, 256)

VOICE_SPECS = {
    "jf_alpha": ("jf_alpha.bin", 1.0),
    "jf_nezumi": ("jf_nezumi.bin", 1.06),
    "jf_tebukuro": ("jf_tebukuro.bin", 1.04),
    "jf_gongitsune": ("jf_gongitsune.bin", 0.95),
}
VOICE_ALIASES = {
    "iru": "jf_alpha",
    "hutao": "jf_nezumi",
    "hu-tao": "jf_nezumi",
    "hu_tao": "jf_nezumi",
    "teto": "jf_tebukuro",
    "kasane-teto": "jf_tebukuro",
    "kasane_teto": "jf_tebukuro",
    "suzume": "jf_gongitsune",
}

jp_voices = {}
for vname, (fname, _spd) in VOICE_SPECS.items():
    vp = root / fname
    if vp.is_file():
        jp_voices[vname] = np.fromfile(vp, dtype=np.float32).reshape(-1, 256)

if "jf_alpha" not in jp_voices:
    raise RuntimeError(f"Voz padrão jf_alpha.bin não encontrada em {root}")

ja_sounds = {
    "N": "ɴ", "cl": "ʔ", "ch": "ʨ", "sh": "ɕ", "j": "ʥ", "ts": "ʦ",
    "f": "ɸ", "y": "j", "r": "ɾ", "g": "ɡ", "z": "ʣ", "pau": ", ", "sil": " ",
}


def resolve_voice(voice: str | None) -> tuple[str, np.ndarray, float]:
    raw = (voice or "jf_alpha").strip().lower()
    name = VOICE_ALIASES.get(raw, raw)
    if name not in jp_voices:
        name = "jf_alpha"
    return name, jp_voices[name], VOICE_SPECS[name][1]


def available_voices() -> list[str]:
    presets = ["teto"] if "jf_tebukuro" in jp_voices else []
    return sorted(jp_voices.keys()) + ["pf_dora"] + presets


def speech_filter(voice: str | None) -> str:
    """Keep raw Kokoro voices unchanged; only Teto's aliases use the stage preset."""
    name = (voice or "").strip().lower()
    if VOICE_ALIASES.get(name) == "jf_tebukuro" and "jf_tebukuro" in jp_voices:
        # Kokoro produces 24 kHz. Raise formants slightly and pitch by ~12% total.
        return (
            "asetrate=24960,aresample=24000,"
            "rubberband=pitch=1.077:tempo=0.98:formant=preserved:pitchq=quality,"
            "highpass=f=110,equalizer=f=370:t=q:w=1:g=-1.5,"
            "equalizer=f=1450:t=q:w=1.3:g=2.3,equalizer=f=3200:t=q:w=1:g=1.4,"
            "equalizer=f=6800:t=q:w=1.5:g=-2,"
            "acompressor=threshold=0.16:ratio=2:attack=8:release=90:makeup=1.2,"
            "alimiter=limit=0.9:level=false:latency=true"
        )
    return (
        "highpass=f=75,equalizer=f=280:t=q:w=1:g=-1.5,"
        "equalizer=f=6200:t=q:w=1.6:g=-1.8,"
        "alimiter=limit=0.9:level=false:latency=true"
    )


def japanese(line: str) -> str:
    # Mantém a pronúncia natural de apelidos latinos curtos (ex.: IU) na voz JP.
    line = re.sub(r"\bIU\b", "イウ", line)

    def convert(p: str) -> str:
        if p.endswith("y") and len(p) > 1:
            return ja_sounds.get(p[:-1], p[:-1]) + "ʲ"
        return ja_sounds.get(p, p.lower())

    return "".join(map(convert, pyopenjtalk.g2p(line).split())) + (
        "?" if line.endswith(("？", "?")) else "."
    )


opts = ort.SessionOptions()
opts.intra_op_num_threads = 3
opts.inter_op_num_threads = 1
opts.add_session_config_entry("session.intra_op_allow_spinning", "0")
model = ort.InferenceSession(
    str(root / "kokoro.onnx"), opts, providers=["CPUExecutionProvider"]
)
_infer_lock = threading.Lock()


def speak(text: str, voice: str | None = None) -> bytes:
    buf = io.BytesIO()
    vname, jp_style, jp_speed = resolve_voice(voice)
    use_dora = (voice or "").strip().lower() == "pf_dora"
    active_style = styles if use_dora else jp_style
    # Decide o idioma no nível da fala inteira: se há japonês na frase, mantém
    # sempre a fonetização japonesa; em PT-BR mantém o timbre jf_alpha (ou voz escolhida).
    utterance_jp = bool(re.search(r"[ぁ-ヿ一-龯]", text))
    lines = [
        l
        for s in re.split(r"(?<=[.!?])\s+|(?<=[。！？])", text)
        for l in textwrap.wrap(s, 110)
    ]
    with wave.open(buf, "wb") as out:
        out.setparams((1, 2, 24000, 0, "NONE", ""))
        for line in lines:
            if not line.strip():
                continue
            jp = utterance_jp or bool(re.search(r"[ぁ-ヿ一-龯]", line))
            ipa = japanese(line) if jp else br.phonemize([line], strip=True)[0]
            ids = [vocab[c] for c in ipa if c in vocab]
            for i in range(0, len(ids), 500):
                chunk = ids[i : i + 500]
                if not chunk:
                    continue
                with _infer_lock:
                    y = model.run(
                        None,
                        {
                            "input_ids": np.array([[0, *chunk, 0]], dtype=np.int64),
                            "style": active_style[[len(chunk) - 1]],
                            "speed": np.array([jp_speed], np.float32),
                        },
                    )[0]
                out.writeframes((np.clip(y, -1, 1) * 30000).astype("<i2").tobytes())
    return buf.getvalue()
