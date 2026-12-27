"""End of speech, method (e): an input-level threshold with a silence timer (the fallback).

Run from experiments/:  uv run python eos_energy.py      -> appends to raw/eos.jsonl
                        uv run python eos_energy.py --only p01-paused-heart --out /tmp/eos.jsonl

32 ms frames; a frame is voiced when its RMS is above -45 dBFS. After at least 100 ms of speech, an end is
declared when the silence run reaches the timer (0.5, 0.7 or 1.0 s); the detection moment is on the audio
clock. On the rendered clips silence is digital zero, so this is a best case: a real room has noise.
"""

import argparse
import json
import wave
from datetime import datetime, timezone
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
FRAME = 0.032
THRESH_DB = -45.0
PAD_S = 2.0  # silence appended, as sttbench --pad 2: the clips carry only 1 s after speech, too short for a 1 s timer


def load(path):
    with wave.open(str(path)) as w:
        return np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).astype(np.float32) / 32768, w.getframerate()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only")
    ap.add_argument("--out", default=str(HERE / "raw/eos.jsonl"))
    a = ap.parse_args()
    clips = [c for c in json.loads((HERE / "audio/clips.json").read_text())["clips"] if not a.only or c["id"] == a.only]
    date = datetime.now(timezone.utc).isoformat()
    with open(a.out, "a") as out:
        for timer in (0.5, 0.7, 1.0):
            for c in clips:
                x, sr = load(HERE / "audio" / c["file"])
                x = np.concatenate([x, np.zeros(int(PAD_S * sr), dtype=np.float32)])
                n = int(FRAME * sr)
                frames = [x[i:i + n] for i in range(0, len(x) - n + 1, n)]
                db = [20 * np.log10(np.sqrt(np.mean(f ** 2)) + 1e-9) for f in frames]
                speech, silence, ends = 0.0, 0.0, []
                for k, d in enumerate(db):
                    if d > THRESH_DB:
                        speech += FRAME
                        silence = 0.0
                    elif speech >= 0.1:
                        silence += FRAME
                        if silence >= timer - 1e-9:
                            ends.append((k + 1) * FRAME)
                            speech, silence = 0.0, 0.0
                false_ends = sum(1 for e in ends if e < c["end_s"] - 0.05)
                detected = next((e for e in ends if e >= c["end_s"] - 0.05), None)
                out.write(json.dumps({
                    "method": "energy-timer", "param": f"{timer} s silence, -45 dBFS, 32 ms frames", "clip_id": c["id"],
                    "kind": c["kind"], "end_s": c["end_s"], "detected_s": detected,
                    "delay_s": None if detected is None else round(detected - c["end_s"], 4),
                    "false_ends": false_ends, "feed": "offline on the audio clock", "pad_s": PAD_S, "date": date}) + "\n")


if __name__ == "__main__":
    main()
