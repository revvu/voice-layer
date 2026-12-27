"""Labels the truth every option is scored against: where his speech starts and ends in each clip, and its pauses.

Forced alignment of the known script (clips.jsonl's text) to the audio, with torchaudio's CTC forced aligner over
wav2vec 2.0 base 960h (MIT, fairseq's weights). Giving the aligner the words he read keeps a podcast's words out of
the labels. Start is the first scripted word's start, end the last scripted word's end, and a gap of 0.3 s or more
between aligned characters (so also inside a
word the aligner stretched over a silence) is a pause. One waveform plot per clip goes to OUT/labels/ to check each label by eye; FIXES below holds
the hand corrections the plots called for, each with its reason. labels.json holds numbers only, never words.
Why no library covers it: the alignment itself is torchaudio's; what is custom is only turning its character spans into a
start, an end and pauses, and the per-clip fixes, which are this bench's own.
"""

from __future__ import annotations

import json
import re

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
import torch
import torchaudio
import torchaudio.functional as F

import common

PAUSE_MIN = 0.3
# Hand corrections after reading the plots: (mic, id) -> {"start"/"end": seconds, "why": ...}.
# Both laptop noise clips: the media is louder than his voice at the laptop's mic, and neither this aligner (best
# fit of the script anywhere in the clip: 3.2 to 3.7 nats per character, against 0.5 to 1.3 on clean clips) nor
# Whisper small.en (it hears only the podcast in b01 and other words in b02) finds his scripted words. A visible gap
# beats a plausible fill: no start or end, and these two leave the found and timing scores (RESULTS.md says so).
NOT_LOCATED = "his words could not be located under the media: no aligner or recogniser found the script"
FIXES: dict[tuple[str, str], dict] = {
    ("laptop", "b01"): {"start": None, "end": None, "pauses": [], "why": NOT_LOCATED},
    ("laptop", "b02"): {"start": None, "end": None, "pauses": [], "why": NOT_LOCATED},
}


def words_of(text: str) -> list[str]:
    return [w for w in (re.sub(r"[^A-Z']", "", t) for t in text.upper().replace("-", " ").split()) if w]


def align(model, dictionary, x16: np.ndarray, words: list[str]) -> list[tuple[float, float]]:
    wave = torch.from_numpy(x16).unsqueeze(0)
    with torch.inference_mode():
        emission, _ = model(wave)
    emission = torch.log_softmax(emission, dim=-1)
    tokens = [dictionary[c] for w in words for c in w]
    ali, scores = F.forced_align(emission, torch.tensor([tokens], dtype=torch.int32), blank=0)
    spans = F.merge_tokens(ali[0], scores[0].exp())
    ratio = wave.size(1) / emission.size(1) / 16000
    # Character spans, not word spans: the aligner can stretch one word over a long silence before it, so a pause
    # is any silence between aligned characters.
    return [(s.start * ratio, s.end * ratio) for s in spans]


def frame_db(x: np.ndarray, sr: int, w: float = 0.032) -> tuple[np.ndarray, np.ndarray]:
    n = int(sr * w)
    k = len(x) // n
    f = x[: k * n].reshape(k, n)
    return np.arange(k) * w, 20 * np.log10(np.maximum(np.sqrt((f ** 2).mean(axis=1)), 1e-7))


def plot(path, x, sr, label, spans):
    t = np.arange(len(x)) / sr
    ft, db = frame_db(x, sr)
    fig, (a, b) = plt.subplots(2, 1, figsize=(12, 4), sharex=True)
    a.plot(t, x, lw=0.3, color="0.3")
    b.plot(ft, db, lw=0.8, color="0.2")
    b.axhline(-45, color="tab:red", lw=0.8, ls="--")
    b.set_ylabel("dBFS (32 ms)")
    b.set_ylim(-90, 0)
    for ax in (a, b):
        for s, e in spans:
            ax.axvspan(s, e, color="tab:blue", alpha=0.12)
        if label["start"] is not None:
            ax.axvline(label["start"], color="tab:green", lw=1.2)
            ax.axvline(label["end"], color="tab:red", lw=1.2)
        for ps, pe in label["pauses"]:
            ax.axvspan(ps, pe, color="tab:orange", alpha=0.35)
    a.set_title(f"{label['mic']} {label['id']} ({label['kind']}): start {label['start']} end {label['end']} "
                f"pauses {label['pauses']}  [blue: words, orange: pauses, red dashed: -45 dBFS]", fontsize=9)
    b.set_xlabel("seconds")
    fig.tight_layout()
    fig.savefig(path, dpi=110)
    plt.close(fig)


def main():
    bundle = torchaudio.pipelines.WAV2VEC2_ASR_BASE_960H
    model = bundle.get_model().eval()
    dictionary = {c: i for i, c in enumerate(bundle.get_labels())}
    plots = common.OUT / "labels"
    plots.mkdir(parents=True, exist_ok=True)
    rows = []
    for mic in common.MICS:
        for clip in sorted(common.manifest(mic), key=lambda d: common.ORDER.index(d["id"])):
            cid = clip["id"]
            x, sr = common.read(common.clip_dir(mic) / f"{cid}.wav")
            row = {"mic": mic, "id": cid, "kind": clip["kind"], "start": None, "end": None, "pauses": []}
            spans = []
            if cid not in common.NO_SPEECH:
                spans = align(model, dictionary, common.at16k(x, sr), words_of(clip["text"]))
                row["start"], row["end"] = round(spans[0][0], 3), round(spans[-1][1], 3)
                row["pauses"] = [[round(a[1], 3), round(b[0], 3)] for a, b in zip(spans, spans[1:])
                                 if b[0] - a[1] >= PAUSE_MIN - 1e-9]
            fix = FIXES.get((mic, cid))
            if fix:
                row.update({k: v for k, v in fix.items() if k in ("start", "end", "pauses")})
                row["fixed"] = fix["why"]
                spans = []  # the aligner's spans were rejected: do not draw them
            plot(plots / f"{mic}-{cid}.png", x, sr, row, spans)
            rows.append(row)
            print(mic, cid, row["start"], row["end"], row["pauses"], flush=True)
    with open(common.HERE / "labels.json", "w") as f:
        f.write("[\n" + ",\n".join(json.dumps(r) for r in rows) + "\n]\n")


if __name__ == "__main__":
    main()
