"""Each option's hearing, as per-frame scores on a 16 kHz clip: [(score, start_s, end_s)], higher is more voice.

Each detector runs through its own project's package at its documented defaults; only the frame-to-turn step is
shared (endrule.py). A threshold turns scores into voice / not voice. Nothing here is custom detection logic.
Why no library covers it: these are thin wrappers that give each package's output one shape. The custom parts are the
app's loudness line (copied from the app, as endrule.py is) and Silero at 256 ms, emulated as the highest of eight
32 ms scores because FluidAudio's Core ML model runs only in Swift.
"""

from __future__ import annotations

import os
import subprocess
import tempfile
from pathlib import Path

import numpy as np
import soundfile as sf

import common
import endrule

SR = 16000
MODELS = common.OUT / "models"


def level(x16):
    """LevelDetector: 32 ms frames, the score is the frame's dBFS (threshold -45 in the app)."""
    db = endrule.frame_dbfs(x16, 512)
    return [(float(d), i * 0.032, (i + 1) * 0.032) for i, d in enumerate(db)]


def webrtc(mode):
    import webrtcvad

    def run(x16):
        vad = webrtcvad.Vad(mode)
        n = 480  # 30 ms at 16 kHz
        pcm = (np.clip(x16, -1, 1) * 32767).astype(np.int16)
        out = []
        for i in range(len(pcm) // n):
            out.append((1.0 if vad.is_speech(pcm[i * n:(i + 1) * n].tobytes(), SR) else 0.0, i * n / SR, (i + 1) * n / SR))
        return out
    return run


_silero = None


def silero(x16):
    """silero-vad's own package, its 512-sample (32 ms) chunks, the model's speech probability."""
    global _silero
    import torch
    from silero_vad import load_silero_vad
    if _silero is None:
        _silero = load_silero_vad(onnx=True)
    _silero.reset_states()
    n = 512
    out = []
    with torch.inference_mode():
        for i in range(len(x16) // n):
            p = _silero(torch.from_numpy(x16[i * n:(i + 1) * n].copy()), SR).item()
            out.append((p, i * n / SR, (i + 1) * n / SR))
    return out


def silero_256(x16):
    """Silero at the app's 256 ms chunks (FluidAudio's 4096 samples): one score per chunk, emulated as the highest of
    its eight 32 ms probabilities (FluidAudio's Core ML model pools them internally; that pooling is not readable)."""
    f = silero(x16)
    out = []
    for k in range(0, len(f) - 7, 8):
        out.append((max(p for p, _, _ in f[k:k + 8]), f[k][1], f[k + 7][2]))
    return out


def ten(x16):
    """TEN VAD's own package (ten-vad), 256-sample hops (16 ms), the model's speech probability."""
    from ten_vad import TenVad
    hop = 256
    vad = TenVad(hop, 0.5)
    pcm = (np.clip(x16, -1, 1) * 32767).astype(np.int16)
    out = []
    for i in range(len(pcm) // hop):
        p, _ = vad.process(pcm[i * hop:(i + 1) * hop])
        out.append((float(p), i * hop / SR, (i + 1) * hop / SR))
    return out


def sherpa_silero(x16):
    """Silero through sherpa-onnx's VoiceActivityDetector (the runtime its Swift package shares), with sherpa's own
    hysteresis set to nothing (min speech and min silence 0) so its is_speech_detected() is the model's frame verdict
    at sherpa's default threshold 0.5; the shared end rule does the rest."""
    import sherpa_onnx
    cfg = sherpa_onnx.VadModelConfig()
    import silero_vad
    # The same model file as the silero row (sherpa-onnx's own silero_vad.onnx download is the older v4 model).
    cfg.silero_vad.model = str(Path(silero_vad.__file__).parent / "data" / "silero_vad.onnx")
    cfg.silero_vad.threshold = 0.5
    cfg.silero_vad.min_silence_duration = 0.0
    cfg.silero_vad.min_speech_duration = 0.0
    cfg.silero_vad.window_size = 512
    cfg.sample_rate = SR
    vad = sherpa_onnx.VoiceActivityDetector(cfg, buffer_size_in_seconds=60)
    n = 512
    out = []
    for i in range(len(x16) // n):
        vad.accept_waveform(x16[i * n:(i + 1) * n])
        out.append((1.0 if vad.is_speech_detected() else 0.0, i * n / SR, (i + 1) * n / SR))
        while not vad.empty():
            vad.pop()
    return out


SOUND_SWIFT = Path(__file__).with_name("soundanalysis.swift")


def apple_sound(x16, window=None):
    """Apple SoundAnalysis' built-in classifier (version1), its "speech" class confidence per window, through a small
    Swift script (soundanalysis.swift). Each window's score covers its last hop, so frames do not overlap."""
    with tempfile.TemporaryDirectory() as d:
        wav = Path(d) / "x.wav"
        sf.write(wav, x16, SR, subtype="PCM_16")
        args = ["swift", str(SOUND_SWIFT), str(wav)] + ([str(window)] if window else [])
        res = subprocess.run(args, capture_output=True, text=True, timeout=300)
        if res.returncode != 0:
            raise RuntimeError(res.stderr.strip()[-400:])
    rows = [tuple(map(float, line.split())) for line in res.stdout.split("\n") if line.strip()]
    out, prev = [], 0.0
    for start, dur, conf in rows:
        end = start + dur
        if end > prev:
            out.append((conf, max(prev, start), end))
            prev = end
    return out


# Each detector: its function and its documented default threshold on its score.
DETECTORS = {
    "level": (level, endrule.FLOOR_DB),
    "webrtc-0": (webrtc(0), 0.5),
    "webrtc-1": (webrtc(1), 0.5),
    "webrtc-2": (webrtc(2), 0.5),
    "webrtc-3": (webrtc(3), 0.5),
    "silero": (silero, 0.5),
    "silero-256ms": (silero_256, 0.5),
    "sherpa-silero": (sherpa_silero, 0.5),
    "ten": (ten, 0.5),
    "apple-sound": (apple_sound, 0.5),  # its default window is 3 s, hop 1.5 s
    "apple-sound-0.5s": (lambda x: apple_sound(x, 0.5), 0.5),  # tuned: the shortest window it allows
}
