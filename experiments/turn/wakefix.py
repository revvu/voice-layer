"""The wake fixes as numbers-only lines in raw/wake-fixes.jsonl: uv run python wakefix.py
(`uv run python wakefix.py clips` first makes the 16 kHz whole-clip copies wakefix/run.sh feeds the recognisers.)

Reads the recognisers' whole-clip output (wakefix/, run as README.md says; transcripts stay under $BENCH_OUT),
Jev's Dec 4 answers (raw/shipped-jev.jsonl) and, if it ran, fix B2's calls ($BENCH_OUT/wakefix/b2-laptop.jsonl).
Each line keeps ids, app names, booleans, scores, counts and times; never a transcript.
Why no library covers it: it applies wake.py's rules to this bench's own outputs.
"""

from __future__ import annotations

import json
from pathlib import Path

import common
import wake

RAW = common.HERE / "raw"
SRC = common.OUT / "wakefix"
NAMES = ["Brindle", "Clock"]  # as the configs name them (shipped.sh)
ACTIVE = ["brindle", "clock"]  # the Dec 4 runs put no app in front, so each is assumed in turn
# Each recogniser row: the engine wakefix/ ran, and the fix it stands for.
ENGINES = {"parakeet": "A0", "parakeet-vocab": "A1", "apple": "A2-plain", "apple-context": "A2",
           "dictation-context": "A2-dictation"}


def transcripts(engine: str, mic: str) -> dict[str, dict] | None:
    p = SRC / f"{engine}-{mic}.jsonl"
    if not p.exists():
        return None
    out = {}
    for line in p.read_text().splitlines():
        line = line[line.find("{"):]  # Core ML may print a warning before a line
        if line:
            d = json.loads(line)
            out[Path(d["file"]).stem if "file" in d else "error"] = d
    return out


def jev_calls(mic: str) -> dict[str, list[dict]]:
    return {r["id"]: r.get("jev") or [] for r in map(json.loads, (RAW / "shipped-jev.jsonl").read_text().splitlines())
            if r["mic"] == mic}


def b1_to(calls: list[dict], active: str) -> str | None:
    """A clip wakes if any of its segments does (as the Dec 4 rows count it); the first waking segment decides."""
    return next((d for d in (wake.b1(j.get("addressed"), j.get("app"), active) for j in calls) if d), None)


def main():
    rows = []
    for mic in common.MICS:
        jev = jev_calls(mic)
        for active in ACTIVE:
            for cid in common.ORDER:
                rows.append({"fix": "B1", "mic": mic, "active": active, "id": cid, "to": b1_to(jev.get(cid, []), active),
                             "addressed": [j.get("addressed") for j in jev.get(cid, [])]})
        for engine, fix in ENGINES.items():
            ts = transcripts(engine, mic)
            if ts is None:
                continue
            if "error" in ts:
                rows.append({"fix": fix, "engine": engine, "mic": mic, "error": ts["error"]["error"][:300]})
                continue
            for cid in common.ORDER:
                d = ts[cid]
                gate = any((j.get("addressed") or 0) >= wake.THRESHOLD for j in jev.get(cid, []))
                rows.append({"fix": fix, "engine": engine, "mic": mic, "id": cid,
                             "name_first": wake.name_first(d["text"], NAMES),
                             "name_anywhere": wake.name_anywhere(d["text"], NAMES), "jev_gate": gate,
                             "words": len(wake.words(d["text"])), "detected": [t.lower() for t in d["detected"]],
                             "asr_s": round(d["asr_s"], 4), "rescore_s": round(d["rescore_s"], 4),
                             "audio_s": round(d["audio_s"], 3)})
        # The combined row: A1's named app first (the shipped name check), else B1; and the same with plain Parakeet
        # (A0), so the vocabulary's own share shows.
        for engine, fix in (("parakeet-vocab", "combined"), ("parakeet", "combined-plain")):
            best = transcripts(engine, mic)
            if best and "error" not in best:
                for active in ACTIVE:
                    for cid in common.ORDER:
                        named = wake.name_first(best[cid]["text"], NAMES)
                        rows.append({"fix": fix, "mic": mic, "active": active, "id": cid,
                                     "to": named or b1_to(jev.get(cid, []), active), "by": "name" if named else "B1"})
    b2 = SRC / "b2-laptop.jsonl"
    if b2.exists():
        for r in map(json.loads, b2.read_text().splitlines()):
            rows.append({"fix": "B2", "mic": "laptop", "active": "brindle", **r})
    with open(RAW / "wake-fixes.jsonl", "w") as f:
        for r in rows:
            f.write(json.dumps(r) + "\n")
    print(len(rows), "lines")


def clips16k():
    """Each whole clip as 16 kHz mono, for the recognisers (under $BENCH_OUT, never the repo)."""
    import soundfile as sf
    for mic in common.MICS:
        (SRC / "clips16k" / mic).mkdir(parents=True, exist_ok=True)
        for cid in common.ORDER:
            x, sr = common.read(common.clip_dir(mic) / f"{cid}.wav")
            sf.write(SRC / "clips16k" / mic / f"{cid}.wav", common.at16k(x, sr), 16000, subtype="FLOAT")


if __name__ == "__main__":
    import sys
    clips16k() if sys.argv[1:] == ["clips"] else main()
