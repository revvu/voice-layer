"""Scores the app's own wake path on his clips (shipped.sh jev-front): uv run python app_wake.py

The jev setting ran once per mic with each app in front (voice-check --front), one clip per call, as the bench scored
each fix with each app active. This only scores: it reads voice-check's lines with shipped.py's reader (its wake()
reading, pending included) and scores them with wake.score, so its rows compare with RESULTS.md's "A0 + B1" rows and
the Dec 4 shipped name check. It writes experiments/turn/app-wake.md and raw/app-wake.jsonl: ids, decisions and
numbers only, never a transcript.
Why no library covers it: it applies this bench's own reader and scorer to the app's own output.
"""

from __future__ import annotations

import json
import re

import common
import shipped
import wake

SRC = common.OUT / "app-wake"
FRONTS = ["brindle", "clock"]
VIA_RE = re.compile(r"^Voice: wake named \S+ via (\S+)")
# The bar: RESULTS.md "Wake fixes", rows A0 + B1 (right app on named), and the Dec 4 shipped name check.
BENCH = {("laptop", "brindle"): "4 (q01, q03, n01, n02)", ("laptop", "clock"): "4 (q01, q03, n01, n02)",
         ("airpods", "brindle"): "5 (q01, n01, n02, p01, b01)", ("airpods", "clock"): "2 (n01, n02)"}
BAR = {("laptop", "brindle"): 4, ("laptop", "clock"): 4, ("airpods", "brindle"): 5, ("airpods", "clock"): 2}
BENCH_UNNAMED = {"laptop": "4 (q02, n03, p02, p03)", "airpods": "5 (q02, n03, p02, p03, b02)"}
DEC4_NAME = {"laptop": "1", "airpods": "1"}
NO_WAKE = common.NOT_FOR_VOICE + common.NO_SPEECH


def rows(front: str, mic: str) -> list[dict]:
    """shipped.wake's rows for one run, with the app its first wake went to and how it found it."""
    shipped.SRC = SRC / front
    out = []
    for r in shipped.wake("jev", mic):
        lines = [d["line"] for d in shipped.lines(SRC / front / f"jev-{mic}" / f"{r['id']}.jsonl") if d.get("event") == "wake"]
        via = next((m.group(1) for m in map(VIA_RE.match, lines) if m), None)
        app = wake.app_name(r["wake_app"]) if r["wake"] == "named" else None
        scores = [j["addressed"] for j in r.get("jev", []) if j.get("addressed") is not None]
        out.append({"option": "app-jev", "mic": mic, "front": front, "id": r["id"], "wake": r["wake"], "to": app,
                    "via": via, "addressed": scores, "segments": r["segments"], "pending": r["pending"],
                    "decided_s": r["decided_s"], "segment_s": r["segment_s"], "model_calls": r["model_calls"],
                    "jev_http": [j["http"] for j in r.get("jev", [])], **({"error": r["error"]} if r.get("error") else {})})
    return out


def line_used() -> float:
    """The "said to Voice?" line the runs used, from voice-check's ready line (the app's default unless overridden)."""
    for path in sorted(SRC.glob("*/jev-*/*.jsonl")):
        for d in shipped.lines(path):
            if d.get("event") == "ready" and d.get("jev_threshold") is not None:
                return d["jev_threshold"]
    raise SystemExit(f"no ready line with jev_threshold under {SRC}")


def listed(ids: list[str]) -> str:
    return f"{len(ids)} ({', '.join(ids) if ids else 'none'})"


def main():
    line = line_used()
    all_rows = {(mic, front): rows(front, mic) for mic in common.MICS for front in FRONTS
                if (SRC / front / f"jev-{mic}").exists()}
    (shipped.RAW / "app-wake.jsonl").write_text("".join(json.dumps(r) + "\n" for rs in all_rows.values() for r in rs))
    md = ["# The app's own wake path on his clips",
          "",
          f"The jev setting as built (an app's name first, then Jev's \"said to Voice?\" at {line} or more, then the app Jev",
          "names, else the app in front), run through voice-check on his 40 padded clips: one run per mic with Brindle in",
          "front and one with Clock in front, one clip per call, Jev called live. `shipped.sh jev-front` runs it;",
          "`app_wake.py` scores it with wake.py's scorer; `raw/app-wake.jsonl` holds the numbers.",
          "A clip wakes if any of its wake lines does; its app is its first wake's. A wake to the plain conversation would",
          "count as wrong on a named clip.",
          "",
          "The line is 0.56, the author's pick on Dec 7. The first run, at 0.5 (commit 504bcc0), woke on x02, a remark to",
          "someone else, in all four runs (Jev scored it 0.51 to 0.55, naming no app), and met the named bar in three of",
          "four (laptop with Clock in front: 3 of 6, bar 4). 0.56 is the lowest line that drops x02 in every run.",
          "",
          "## Beside the bench",
          "",
          "| Row | Mic | App in front | Right app on named (6) | Wrong app on named | Missed named | Wakes on unnamed for-Voice (8) | False wakes, not for Voice (4) | False wakes, no speech (2) | Pending |",
          "|---|---|---|---|---|---|---|---|---|---|"]
    verdict = []
    for (mic, front), rs in all_rows.items():
        s = wake.score({r["id"]: r["to"] for r in rs})
        md.append(f"| bench A0 + B1 | {mic} | {front.title()} | {BENCH[(mic, front)]} | | | {BENCH_UNNAMED[mic]} | 0 (none) | 0 (none) | |")
        md.append(f"| **the app (this run)** | {mic} | {front.title()} | {listed(s['right'])} | {listed(s['wrong'])} | "
                  f"{', '.join(s['missed_named']) or 'none'} | {listed(s['unnamed'])} | {listed(s['fnv'])} | {listed(s['fns'])} | "
                  f"{', '.join(r['id'] for r in rs if r['pending']) or 'none'} |")
        false = s["fnv"] + s["fns"]
        verdict.append((mic, front, len(s["right"]), BAR[(mic, front)], false))
    for mic in common.MICS:
        md.append(f"| Dec 4 shipped name check | {mic} | neither | {DEC4_NAME[mic]} | | | 0; drops these by design | 0 (none) | 0 (none) | |")
    md += ["", "## The bar", ""]
    for mic, front, right, bar, false in verdict:
        ok = right >= bar and not false
        md.append(f"- {mic}, {front.title()} in front: right app on named {right}, bar {bar}; false wakes "
                  f"{', '.join(false) or 'none'}: **{'meets' if ok else 'misses'}**.")
    md += ["", "## Per clip: named, and said to someone else", "",
           "Name check hit: the turn opened with an app's name (route `name`, no Jev call). Jev's score: its \"said to",
           "Voice?\" answers, one per segment it was asked about. Went to: the app of the clip's first wake.",
           "", "| Clip | Mic | App in front | Name check hit | Jev's score | Went to | Route |", "|---|---|---|---|---|---|---|"]
    for cid in common.NAMED + common.NOT_FOR_VOICE:
        for (mic, front), rs in all_rows.items():
            r = next(x for x in rs if x["id"] == cid)
            score = ", ".join(f"{a:.2f}" for a in r["addressed"]) or "not asked"
            md.append(f"| {cid}{' (names ' + common.NAMED_APP[cid].title() + ')' if cid in common.NAMED_APP else ''} | {mic} | "
                      f"{front.title()} | {'yes' if r['via'] == 'name' else 'no'} | {score} | {r['to'] or 'no wake'} | {r['via'] or ''} |")
    md += ["", "## Highest \"said to Voice?\" score on the remarks to someone else", "",
           "| Clip | Laptop | AirPods |", "|---|---|---|"]
    for cid in common.NOT_FOR_VOICE:
        cells = []
        for mic in ("laptop", "airpods"):
            sc = [a for front in FRONTS for r in all_rows.get((mic, front), []) if r["id"] == cid for a in r["addressed"]]
            cells.append(f"{max(sc):.2f}" if sc else "not asked")
        md.append(f"| {cid} | {cells[0]} | {cells[1]} |")
    (common.HERE / "app-wake.md").write_text("\n".join(md) + "\n")
    print("\n".join(md))


if __name__ == "__main__":
    main()
