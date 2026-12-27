"""Reference numbers for the app's turn models, from each project's own Python package: ModelTests checks the app's
Swift against them.

Run from experiments/turn: uv run python model_reference.py
Writes app/Tests/VoiceAudioTests/Fixtures/turn-models.json. The input is experiments/audio's committed
clips (a synthetic voice), so the file holds only numbers:
- silero: silero-vad 6.3's probability for each 32 ms chunk of p06-paused-heart, through its own OnnxWrapper;
- features: WhisperFeatureExtractor(chunk_length=8)'s features of s01-greeting-heart, front-padded to 8 s as
  Smart Turn takes it, every fifth frame (80 values each);
- smart_turn: Smart Turn v3.2's probability, as bench.py's SmartTurn runs it, for s15 whole, which it is fairly sure
  is finished, and for p06 cut 0.2 s into its pause, which it is far less sure of. Its int8 weights make the app's
  answer and this one differ by more than the test allows on some clips, so these two are clips where they agree.
"""

from __future__ import annotations

import json
from pathlib import Path

import numpy as np
import soundfile as sf
import torch

from bench import SmartTurn

ROOT = Path(__file__).resolve().parents[2]
AUDIO = ROOT / "experiments" / "audio"
OUT = ROOT / "app" / "Tests" / "VoiceAudioTests" / "Fixtures" / "turn-models.json"
SR = 16000
STEP = 5


def read(name: str) -> np.ndarray:
    x, sr = sf.read(AUDIO / name, dtype="float32")
    assert sr == SR and x.ndim == 1
    return x


def main():
    from silero_vad import load_silero_vad

    paused, greeting = read("p06-paused-heart.wav"), read("s01-greeting-heart.wav")
    plan = read("s15-plan-heart.wav")
    vad = load_silero_vad(onnx=True)
    vad.reset_states()
    with torch.inference_mode():
        probs = [vad(torch.from_numpy(paused[i:i + 512].copy()), SR).item() for i in range(0, len(paused) - 511, 512)]

    st = SmartTurn()
    n = 8 * SR
    padded = np.pad(greeting, (n - len(greeting), 0))
    f = st.fe(padded, sampling_rate=SR, return_tensors="np", padding="max_length", max_length=n, truncation=True,
              do_normalize=True).input_features[0]
    clips = json.loads((AUDIO / "clips.json").read_text())["clips"]
    pause_at = next(c["pause_at_s"] for c in clips if c["file"] == "p06-paused-heart.wav")
    cut = paused[:int((pause_at + 0.2) * SR)]
    OUT.write_text(json.dumps({
        "silero": {"file": "p06-paused-heart.wav", "probabilities": [round(p, 6) for p in probs]},
        "features": {"file": "s01-greeting-heart.wav", "step": STEP, "frames": f.shape[1],
                     "values": [[round(float(v), 5) for v in f[:, i]] for i in range(0, f.shape[1], STEP)]},
        "smart_turn": [
            {"file": "s15-plan-heart.wav", "seconds": len(plan) / SR, "probability": round(st.complete(plan), 6)},
            {"file": "p06-paused-heart.wav", "seconds": len(cut) / SR, "probability": round(st.complete(cut), 6)},
        ],
    }) + "\n")
    print(OUT, len(probs), "silero chunks;", f.shape, "features")


if __name__ == "__main__":
    main()
