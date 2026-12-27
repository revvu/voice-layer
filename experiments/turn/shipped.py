"""Turns voice-check's output (shipped.sh) into numbers-only lines on clip time, in raw/shipped-*.jsonl.

voice-check reports times on its input clock, where each clip starts at `at`, the sample its pump queued it at; it
does not print `at`, but prints true_start_s = at + speech.start, with speech.start from LivePump.speech (10 ms windows
above -60 dBFS on the clip). So at = true_start_s - speech.start, with speech.start recomputed here on the same 16 kHz
clip, cross-checked against true_end_s - speech.end. Clip time = voice-check time - at. Transcripts, replies and
anything else holding his words are dropped; only ids, decisions and times are kept.
Why no library covers it: voice-check's output format is this repo's own.
"""

from __future__ import annotations

import json
import re

import numpy as np

import common

RAW = common.HERE / "raw"
SRC = common.OUT / "shipped"
WAKE_RE = re.compile(r"^Voice: wake (named (\S+)|not open|dropped)\s.*?([\d.]+)s decided ([\d.]+)s")


def pump_speech(x16: np.ndarray) -> tuple[float, float]:
    """LivePump.speech in VoiceCheck.swift: first and last 10 ms window louder than -60 dBFS."""
    w = 160
    k = (len(x16) - 1) // w  # stride(from: 0, to: count - w, by: w)
    f = x16[: k * w].reshape(k, w).astype(np.float64)
    loud = np.nonzero(20 * np.log10(np.maximum(np.sqrt((f ** 2).mean(axis=1)), 1e-7)) > -60)[0]
    if len(loud) == 0:
        return 0.0, 0.0
    return loud[0] * w / 16000, (loud[-1] + 1) * w / 16000


def clip_of(audio: str) -> str:
    return audio.removesuffix(".wav")


def lines(path):
    for line in path.read_text().splitlines():
        line = line[line.find("{"):]  # Core ML may print a warning before the first line
        if line:
            yield json.loads(line)


def at_of(d, mic, cid):
    """Where voice-check's pump put the clip, recovered from its true start and, as a check, its true end."""
    p = common.loop_path(mic) if cid == "b03-loop30" else common.padded_path(mic, cid)
    x, sr = common.read(p)
    x16 = common.at16k(x, sr)
    s0, s1 = pump_speech(x16)
    return d["true_start_s"] - s0, d["true_end_s"] - s1, len(x16) / 16000


def base_row(kind, mic, cid, d):
    at, at_check, clip_s = at_of(d, mic, cid)
    row = {"option": {"converse": "shipped-level", "name": "shipped-name", "jev": "shipped-jev"}[kind],
           "mic": mic, "id": cid, "at_s": round(at, 3), "at_check_s": round(at_check, 3), "clip_s": round(clip_s, 3)}
    ds = d.get("detected_start_s")
    row["detected_start"] = None if ds is None else round(ds - at, 3)
    if d.get("error"):
        row["error"] = d["error"]
    return row, at


def converse(mic):
    """One long voice-check run: each row is its own clip (it waits for the turn to end before the next)."""
    rows = []
    for d in lines(SRC / f"converse-{mic}.jsonl"):
        if "audio" not in d:
            continue
        cid = clip_of(d["audio"])
        row, at = base_row("converse", mic, cid, d)
        de = d.get("detected_end_s")
        row["detected_end"] = None if de is None else round(de - at, 3)
        row["ended_by"] = d.get("ended_by")
        row["turn"] = "transcript" in d  # a turn reached the model (the words themselves are not kept)
        if cid in common.NAMED:  # did the recogniser write the app's name, and first? Booleans only, never the words
            words = re.findall(r"[a-z]+", (d.get("transcript") or "").lower())
            name = common.NAMED_APP[cid].lower()
            row["name_heard"] = name in words
            row["name_first"] = words[:1] == [name]
        rows.append(row)
    return rows


def wake(kind, mic):
    """One voice-check run per clip (shipped.sh): the clip, then the room clip twice. Every wake line and Jev call in
    the file is the clip's; the clip decides "named" if any of its segments named an app, else "not_open", else
    "dropped", else "none". `pending` marks a file whose last trailer still decided something, so a later segment
    may be missing."""
    rows = []
    for cid in common.ORDER:
        path = SRC / f"{kind}-{mic}" / f"{cid}.jsonl"
        if not path.exists():
            continue
        ds = list(lines(path))
        clips = [d for d in ds if "audio" in d]
        row, at = base_row(kind, mic, cid, clips[0])
        ed = clips[0].get("end_delay_s")
        row["detected_end"] = None if ed is None else round(clips[0]["true_end_s"] + ed - at, 3)
        wl = [m for m in (WAKE_RE.match(d["line"]) for d in ds if d.get("event") == "wake") if m]
        kinds = ["named" if m.group(1).startswith("named") else m.group(1).replace(" ", "_") for m in wl]
        pick = next((k for k in ("named", "not_open", "dropped") if k in kinds), None)
        m = wl[kinds.index(pick)] if pick else None
        row["wake"] = pick or "none"
        row["wake_app"] = m.group(2) if m and m.group(2) else None
        row["segment_s"] = float(m.group(3)) if m else None
        row["decided_s"] = float(m.group(4)) if m else None
        row["segments"] = len(wl)
        row["pending"] = len(clips) < 3 or clips[-1].get("wake") != "none"
        row["model_calls"] = sum(d.get("model_calls") or 0 for d in clips)
        if kind == "jev":
            row["jev"] = [j for j in (jev_numbers(d.get("line")) for d in ds if d.get("event") == "lookup") if j]
        rows.append(row)
    return rows


JEV_RE = re.compile(r"^Voice: jev(?: addressed ([\d.]+) app (\S+) ([\d.]+))? HTTP (\S+) ([\d.]+)s"
                    r"(?: tokens (\d+|\?)/(\d+|\?))?")


def jev_numbers(line: str | None) -> dict | None:
    """Jev's line (JevClient.logLine): both probabilities, the chosen app's id, HTTP status, round trip and tokens.
    It never holds his words."""
    m = JEV_RE.match(line or "")
    if not m:
        return None
    num = lambda v: None if v in (None, "?") else float(v)
    return {"addressed": num(m.group(1)), "app": m.group(2), "app_p": num(m.group(3)), "http": m.group(4),
            "seconds": num(m.group(5)), "tokens_in": num(m.group(6)), "tokens_out": num(m.group(7))}


def main():
    RAW.mkdir(exist_ok=True)
    for kind in ("converse", "name", "jev"):
        rows = []
        for mic in common.MICS:
            if kind == "converse":
                rows += converse(mic) if (SRC / f"converse-{mic}.jsonl").exists() else []
            else:
                rows += wake(kind, mic)
        if rows:
            with open(RAW / f"shipped-{kind}.jsonl", "w") as f:
                for r in rows:
                    f.write(json.dumps(r) + "\n")
            print(kind, len(rows), "lines")


if __name__ == "__main__":
    main()
