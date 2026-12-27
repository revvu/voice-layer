"""Summarise a wake-mode clip run: python3 wake/analyze.py wake/raw/run.jsonl (from experiments/), or run-jev.jsonl.

Joins each raw line to clips.json by file name and prints missed wakes (addressed clips not named), false wakes
(any other clip that became a turn), end-of-turn delay after the true end, and time from the true end of speech to
the first spoken word of a named turn. For a jev run it adds wrong-app turns, Jev's round trip, its tokens and the
cost per hour of room talk.
"""

import json
import statistics
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
# Runs recorded with the earlier clips name other voices in their file names, so the join is by clip number alone.
clips = {c["file"].split("-")[0]: c for c in json.loads((HERE / "audio" / "clips.json").read_text())["clips"]}
rows = [json.loads(l) for l in open(sys.argv[1]) if '"audio"' in l]


def stats(xs):
    xs = sorted(xs)
    return f"median {statistics.median(xs):.3f} s, min {xs[0]:.3f} s, max {xs[-1]:.3f} s (n={len(xs)})"


addressed = [r for r in rows if clips[r["audio"].split("-")[0]]["addressed"]]
others = [r for r in rows if not clips[r["audio"].split("-")[0]]["addressed"]]
missed = [r["audio"] for r in addressed if r["wake"] != "named"]
false = [r["audio"] for r in others if r["wake"] != "dropped"]
print(f"clips: {len(rows)} ({len(addressed)} addressed, {len(others)} not addressed or chatter)")
print(f"missed wakes: {len(missed)}/{len(addressed)} {missed}")
print(f"false wakes: {len(false)}/{len(others)} {false}")
print(f"dropped lines with a transcript field: {sum('transcript' in r for r in rows if r['wake'] == 'dropped')}")
print(f"dropped clips that showed a state other than listening: {sum(bool(r['shown_states']) for r in rows if r['wake'] == 'dropped')}")
print(f"dropped clips that called a model: {sum(r['model_calls'] for r in rows if r['wake'] == 'dropped')}")
print("end-of-turn delay after the true end, all clips:", stats([r["end_delay_s"] for r in rows if r["end_delay_s"] is not None]))
print("wake decision after the end of speech, all clips:",
      stats([float(r["wake_line"].split("decided ")[1].rstrip("s")) for r in rows if r["wake_line"]]))
print("first word after the true end, named turns:", stats([r["first_word_s"] for r in addressed if r.get("first_word_s") is not None]))
print(f"named turns that ran the app's tool: {sum(bool(r.get('tool_calls')) for r in addressed)}/{len(addressed)}")

print(f"wrong app: {sum(1 for r in addressed if r['wake'] == 'named' and r.get('instance') != clips[r['audio'].split('-')[0]]['app'])}")
jev = [r["jev_line"] for r in rows if r.get("jev_line")]
if jev:
    import re
    rtt = [float(re.search(r" ([0-9.]+)s", l).group(1)) for l in jev]
    toks = [tuple(map(int, m.groups())) for l in jev if (m := re.search(r"tokens (\d+)/(\d+)", l))]
    versions = sorted({l.rsplit(" ", 1)[1] for l in jev if "tokens" in l})
    statuses = sorted({re.search(r"HTTP (\S+)", l).group(1) for l in jev})
    print(f"jev calls: {len(jev)} of {len(rows)} clips; statuses {statuses}; versions {versions}")
    print("jev round trip:", stats(rtt))
    for g in ("addressed", "unnamed", "not_addressed", "chatter"):
        sub = [r for r in rows if clips[r["audio"].split("-")[0]]["kind"] == g]
        print(f"  {g}: {len(sub)} clips, turns {sum(r['wake'] == 'named' for r in sub)}, dropped {sum(r['wake'] == 'dropped' for r in sub)}")
    ins = [t[0] for t in toks]
    outs = [t[1] for t in toks]
    print(f"tokens per call: input median {statistics.median(ins)}, max {max(ins)}; output median {statistics.median(outs)}, max {max(outs)}")
    # One call per segment; a segment every 5 s of room talk is 720 calls an hour. Input is $42 per billion tokens
    # (typesafe.ai, Dec 3, 2026); output has no published price, so it is shown as tokens only.
    per_hour_in = statistics.mean(ins) * 720
    print(f"cost per hour of room talk (input only, 720 calls): {per_hour_in:.0f} input tokens = ${per_hour_in * 42e-9:.4f}; "
          f"{statistics.mean(outs) * 720:.0f} output tokens at no published price")
    print(f"cost per month at 2 h a day (60 h, input only): ${per_hour_in * 60 * 42e-9:.3f}")
