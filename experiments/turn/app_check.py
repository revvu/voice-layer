"""The app's own hands-free path (Silero at 0.7, Smart Turn ending the turn) on his 40 padded clips, through voice-check.

Run from experiments/turn, after common.py has made the padded copies and the app is built (make -C app app):
  uv run python app_check.py run     voice-check --converse over each mic's 20 clips and the b03 30 s loop
  uv run python app_check.py score   raw/app-converse.jsonl (numbers and ids only) and app-check.md
voice-check's own lines hold his words (transcripts, replies), so they stay under $BENCH_OUT/app-check/; the
score step keeps only ids, decisions and times on clip time, as shipped.py does for the Dec 4 shipped row.
voice-check reports the first turn per clip, so an early cut shows as a first turn ending before his last word in
labels.json. Its own count of ends decided before its loudness end (ends_before_true_end) is kept as a column only: that
end is the last sound above -45 dBFS, which the 5 s room padding moves seconds past his last word.
Why no library covers it: it calls the app's own harness and scores with this bench's score.py.
"""

from __future__ import annotations

import json
import subprocess
import sys

import common
import report
from shipped import at_of, lines

RAW = common.HERE / "raw"
SRC = common.OUT / "app-check"
VC = common.HERE.parents[1] / "app" / ".build" / "Voice.app" / "Contents" / "MacOS" / "voice-check"
OPTION = "silero 0.7 + smart turn (app)"
FALLBACK = 4.0  # EndOfSpeech.fallback, raised from 3 s by the author on Dec 6
# Measured on Dec 6 (the bench's smart_turn_segments on Silero 0.7 frames, FALLBACK 4 s, the clip shifted 0 to 30 ms in
# 16 steps): whether Smart Turn calls a pause finished depends on where the 32 ms frames fall on the audio.
ALIGNMENT = {
    ("airpods", "p01"): " Whether it does is a coin flip: shifting the clip by 0 to 30 ms, in 16 steps, cuts it in 8 of them, "
                        "since Smart Turn's answer at that pause swings across 0.5 with where the 32 ms frames fall (from "
                        "below 0.3 to 0.74 across 8 shifts; 0.805 in this run). Raising the 0.5 cutoff to 0.8 would save it but make about 1 in 12 real ends wait the full 4 s.",
    ("airpods", "p03"): " Shifting the clip by 0 to 30 ms, in 16 steps, cuts it in 1 of them.",
    ("laptop", "p03"): " Shifting the clip by 0 to 30 ms, in 16 steps, cuts it in 1 of them.",
}


def run():
    SRC.mkdir(parents=True, exist_ok=True)
    for mic in ("laptop", "airpods"):
        files = [str(common.padded_path(mic, c)) for c in common.ORDER] + [str(common.loop_path(mic))]
        dest = SRC / f"converse-{mic}.jsonl"
        with open(dest, "w") as out:
            subprocess.run([str(VC), "--converse", *files, "--level", "2", "--model", "claude-haiku-5-5",
                            "--claude-dir", str(SRC / "claude")], stdout=out, check=True)
        print(mic, sum(1 for _ in open(dest)), "lines", flush=True)


def rows(mic):
    out = []
    for d in lines(SRC / f"converse-{mic}.jsonl"):
        if "audio" not in d:
            continue
        cid = d["audio"].removesuffix(".wav")
        at, at_check, clip_s = at_of(d, mic, cid)
        ds, de = d.get("detected_start_s"), d.get("detected_end_s")
        out.append({"option": OPTION, "mic": mic, "id": cid, "at_s": round(at, 3), "at_check_s": round(at_check, 3),
                    "clip_s": round(clip_s, 3), "detected_start": None if ds is None else round(ds - at, 3),
                    "detected_end": None if de is None else round(de - at, 3),
                    "ends_before_true_end": d.get("ended_before_true_end", 0), "turn": "transcript" in d,
                    **({"error": d["error"]} if d.get("error") else {})})
    return out


def scored_lines(rs):
    """As report.shipped_level_lines: the first turn as (start, quiet start unknown, end); an end only voice-check's
    digital silence after the tail gave counts as never ended."""
    out = []
    for r in rs:
        segs = []
        if r["detected_start"] is not None:
            end = r["detected_end"]
            if end is not None and end > r["clip_s"]:
                end = None
            segs = [[r["detected_start"], None, end]]
        out.append({"id": r["id"], "segments": segs, "ends_before": r["ends_before_true_end"]})
    return out


def table(mic, labels, mine):
    head = ["| Path | Found | Missed | False turns | Start lag (median) | End delay median / max | Never ended | "
            "Early cuts | b03 looped 30 s |", "|---|---|---|---|---|---|---|---|---|"]
    body = []
    for name, ls in (("Dec 4 shipped (loudness line, 0.7 s pause)", report.shipped_level_lines(mic)),
                     ("**this build** (Silero 0.7, Smart Turn)", mine)):
        s, b03, _ = report.summarise_lines(ls, labels, mic)
        body.append(f"| {name} | {s.found}/{s.speech_clips} | {report.ids(s.missed)} | {s.false_turns} "
                    f"({report.ids(s.false_on)}) | {report.fmt(s.start_lag_median)} | {report.fmt(s.end_delay_median)} / "
                    f"{report.fmt(s.end_delay_max)} | {len(s.never_ended)} ({report.ids(s.never_ended)}) | "
                    f"{s.early_cuts} ({report.ids(s.early_on)}) | {report.held(b03)} |")
    return "\n".join(head + body)


def verdict(mic, labels, mine):
    s, b03, unscored = report.summarise_lines(mine, labels, mic)
    cut = sorted(c for c in s.early_on if c in common.PAUSE_CLIPS)
    media = b03 is None or bool(b03["segments"])
    checks = [
        (f"every scored speech clip found ({s.found}/{s.speech_clips})", s.found == s.speech_clips and s.speech_clips > 0),
        (f"no pause clip (p01 to p04) cut early ({report.ids(cut)})", not cut),
        (f"no turn open while b03's media plays (30 s loop: {report.held(b03)})", not media),
    ]
    return checks, unscored


def score():
    labels = {(r["mic"], r["id"]): r for r in json.loads((common.HERE / "labels.json").read_text())}
    allrows = []
    md = ["# The app's hands-free path on his clips", "",
          "Silero VAD at 0.7 on 32 ms chunks decides speech; a turn starts after 0.3 s of it; at 0.2 s of quiet Smart "
          f"Turn v3.2 is asked once whether the turn is complete, a yes ends it, and {FALLBACK:.0f} s of quiet ends it anyway.",
          "Run through voice-check `--converse --level 2`, the app's own listener, on each mic's 20 padded clips (each "
          "clip plus 5 s of that mic's room clip) and b03 looped to 30 s; made by `app_check.py`, from "
          "`raw/app-converse.jsonl`.", "",
          "voice-check reports the first turn per clip, so an early cut shows as a first turn ending more than 0.05 s "
          "before his last word in labels.json. The last column is voice-check's own count of ends decided before its loudness "
          "end (the last sound above -45 dBFS), which the room padding pushes seconds past his last word, so it is shown "
          "but not scored. The Dec 4 shipped "
          "row is from `raw/shipped-converse.jsonl`, scored the same way.", ""]
    passed, why = True, []
    for mic in ("airpods", "laptop"):
        rs = rows(mic)
        allrows += rs
        mine = scored_lines(rs)
        checks, unscored = verdict(mic, labels, mine)
        passed &= all(ok for _, ok in checks)
        s, b03, _ = report.summarise_lines(mine, labels, mic)
        for c in (c for c in s.early_on if c in common.PAUSE_CLIPS):
            longest = max((b - a for a, b in labels[(mic, c)]["pauses"]), default=0)
            why.append(f"{mic} {c}: his longest pause is {longest:.2f} s"
                       + (f", longer than the {FALLBACK:.0f} s fallback, so the rule ends the turn inside it whatever Smart "
                          "Turn says." if longest > FALLBACK else ", inside the fallback, so Smart Turn said finished."
                          + ALIGNMENT.get((mic, c), "")))
        if b03 and b03["segments"]:
            why.append(f"{mic} b03 loop: Silero's probability on this media sits near 0.7. The run feeds every clip to one "
                       "listener, as the app hears a video start in a quiet room, so Silero's state carries over from the "
                       "clip before; Silero's own Python package on the same audio with the same carried state crosses 0.7 "
                       "for 0.74 s at 0.93 s, and from a fresh state never crosses it for long enough to start a turn. "
                       "The bench runs each clip from a fresh state.")
        md += [f"## {mic.capitalize()}", "", table(mic, labels, mine), "",
               *[f"- {'Pass' if ok else '**Fail**'}: {text}." for text, ok in checks]]
        if unscored:
            md.append(f"- Not scored (labels.json's `fixed`, his words not locatable under the media): {', '.join(unscored)}.")
        md += ["", "| Clip | His speech | First turn | Ends before voice-check's loudness end |", "|---|---|---|---|"]
        for l in mine:
            lab = labels.get((mic, l["id"]), {})
            sp = "–" if lab.get("start") is None else f"{lab['start']:.2f}–{lab['end']:.2f} s"
            seg = "no turn" if not l["segments"] else (
                f"{l['segments'][0][0]:.2f}–" + ("never ended" if l["segments"][0][2] is None else f"{l['segments'][0][2]:.2f} s"))
            md.append(f"| {l['id']} | {sp} | {seg} | {l['ends_before']} |")
        md.append("")
    if why:
        md += ["## Why the misses", "", *[f"- {w}" for w in why], ""]
    md += ["## Verdict", "", "Meets his bar on both mics." if passed else (
        "**Misses his bar**: see the failed lines above. The author chose on Dec 7 to ship with these misses, keeping Smart "
        "Turn's cutoff at 0.5: against the Dec 4 shipped path it finds every clip, cuts fewer pauses and ends the media "
        "turn instead of holding it open."), ""]
    with open(RAW / "app-converse.jsonl", "w") as f:
        for r in allrows:
            f.write(json.dumps(r) + "\n")
    (common.HERE / "app-check.md").write_text("\n".join(md))
    print("pass" if passed else "fail")


if __name__ == "__main__":
    {"run": run, "score": score}[sys.argv[1]]()
