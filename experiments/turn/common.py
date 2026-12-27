"""Shared by the bench: where the clips are, how they are grouped, and the padded copies every option runs on.

The clips are the author's own recordings and never enter git: they are read by absolute path (VOICE_CLIPS overrides
the folder), and the padded copies go under BENCH_OUT (BENCH_OUT overrides it), never into the repo.
Nothing here writes a clip's words anywhere.
Why no library covers it: it is this bench's own clip list and padding; reading and resampling use soundfile and soxr.
"""

from __future__ import annotations

import json
import os
from pathlib import Path

import numpy as np
import soundfile as sf
import soxr

HERE = Path(__file__).resolve().parent
CLIPS = Path(os.environ.get("VOICE_CLIPS") or Path.home() / "voice-clips")
# Each mic's recordings sit in one folder of CLIPS whose name ends in the mic's name.
MICS = ("airpods", "laptop")
OUT = Path(os.environ.get("BENCH_OUT") or HERE / ".out")
PADDED = OUT / "padded"
TAIL_S = 5.0  # each clip is followed by this much of the same mic's room clip, z01, looped as needed
LOOP_S = 30.0  # b03 alone, looped to this length: does background media ever let a turn end?

# Groups, from clips.jsonl's kind and the brief: which clips hold his speech, which are for Voice, which name an app.
NO_SPEECH = ["z01", "b03"]
NAMED = ["q01", "q03", "n01", "n02", "p01", "b01"]  # for Voice, an app's name first (Brindle or Clock)
UNNAMED = ["q02", "n03", "p02", "p03", "p04", "s01", "s02", "b02"]  # for Voice, no name
NOT_FOR_VOICE = ["x01", "x02", "x03", "x04"]  # x03 holds "Brindle" mid-sentence
SPEECH = NAMED + UNNAMED + NOT_FOR_VOICE
PAUSE_CLIPS = ["p01", "p02", "p03", "p04"]
ORDER = ["z01", "q01", "q02", "q03", "n01", "n02", "n03", "p01", "p02", "p03", "p04", "s01", "s02",
         "x01", "x02", "x03", "x04", "b01", "b02", "b03"]
NAMED_APP = {"q01": "brindle", "q03": "brindle", "n01": "brindle", "n02": "clock", "p01": "brindle", "b01": "brindle"}


def clip_dir(mic: str) -> Path:
    found = sorted(d for d in CLIPS.glob(f"*{mic}") if d.is_dir())
    if len(found) != 1:
        raise SystemExit(f"want one folder ending in {mic!r} under {CLIPS}, found {len(found)}")
    return found[0]


def manifest(mic: str) -> list[dict]:
    """clips.jsonl for one mic: mic, id, kind, how, text. Keep the text in memory only."""
    with open(clip_dir(mic) / "clips.jsonl") as f:
        return [json.loads(line) for line in f if line.strip()]


def read(path: Path) -> tuple[np.ndarray, int]:
    x, sr = sf.read(path, dtype="float32", always_2d=True)
    return x.mean(axis=1), sr


def at16k(x: np.ndarray, sr: int) -> np.ndarray:
    return x if sr == 16000 else soxr.resample(x, sr, 16000).astype(np.float32)


def room(mic: str) -> tuple[np.ndarray, int]:
    return read(clip_dir(mic) / "z01.wav")


def looped(x: np.ndarray, n: int) -> np.ndarray:
    return np.tile(x, int(np.ceil(n / len(x))))[:n]


def padded_path(mic: str, cid: str) -> Path:
    return PADDED / mic / f"{cid}.wav"


def loop_path(mic: str) -> Path:
    return PADDED / mic / "b03-loop30.wav"


def make_padded() -> None:
    """Each clip followed by TAIL_S of that mic's room (never digital silence), and b03 looped to LOOP_S."""
    for mic in MICS:
        (PADDED / mic).mkdir(parents=True, exist_ok=True)
        r, rsr = room(mic)
        for cid in ORDER:
            x, sr = read(clip_dir(mic) / f"{cid}.wav")
            assert sr == rsr
            y = np.concatenate([x, looped(r, int(TAIL_S * sr))])
            sf.write(padded_path(mic, cid), y, sr, subtype="PCM_16")
        b, sr = read(clip_dir(mic) / "b03.wav")
        sf.write(loop_path(mic), looped(b, int(LOOP_S * sr)), sr, subtype="PCM_16")


def labels() -> dict[tuple[str, str], dict]:
    with open(HERE / "labels.json") as f:
        return {(d["mic"], d["id"]): d for d in json.load(f)}


if __name__ == "__main__":
    make_padded()
    print(f"padded copies in {PADDED}")
