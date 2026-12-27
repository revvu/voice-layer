"""Scores the name wake mode on his clips, before and after the near-spelling pass: uv run python name_close.py BASE BRANCH

BASE and BRANCH are the BENCH_OUT folders of two `shipped.sh name` runs, one on the build before the near-spelling pass
and one on the build with it (each holds shipped/name-<mic>/<clip>.jsonl, one voice-check call per clip). A clip rerun
on its own after a named clip was lost goes in <folder>/rerun/shipped/name-<mic>/<clip>.jsonl and replaces that clip's
first run. This only scores: it reads voice-check's lines with shipped.py's reader (its wake() reading) and writes
experiments/turn/name-close.md and raw/name-close.jsonl: ids, decisions and numbers only, never a transcript.
The pass rule, fixed before the runs: on each mic, no clip but the six named wakes on the branch, and every named clip
the base caught, the branch catches for the same app.
Why no library covers it: it applies this bench's own reader to the app's own output.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

import common
import shipped
import wake


def run(folder: Path, mic: str) -> dict[str, dict]:
    """shipped.wake's rows for one build and mic, by clip, with any rerun in place of the first run."""
    shipped.SRC = folder / "shipped"
    out = {r["id"]: {**r, "rerun": False} for r in shipped.wake("name", mic)}
    rerun = folder / "rerun" / "shipped"
    if (rerun / f"name-{mic}").exists():
        shipped.SRC = rerun
        ids = {p.stem for p in (rerun / f"name-{mic}").glob("*.jsonl")}
        for r in shipped.wake("name", mic):
            if r["id"] in ids:
                out[r["id"]] = {**r, "rerun": True}
    return out


def woke(r: dict) -> str | None:
    """The app a clip woke ("named" or "not_open"), else None."""
    if r["wake"] == "named":
        return wake.app_name(r["wake_app"])
    return "not open" if r["wake"] == "not_open" else None


def listed(ids: list[str]) -> str:
    return f"{len(ids)} ({', '.join(ids) if ids else 'none'})"


def main():
    base, branch = Path(sys.argv[1]), Path(sys.argv[2])
    rows, md_rows, verdict = [], [], []
    for mic in common.MICS:
        runs = {"base": run(base, mic), "branch": run(branch, mic)}
        caught = {}
        for build, rs in runs.items():
            right = [c for c in common.NAMED if woke(rs[c]) == common.NAMED_APP[c]]
            wrong = [c for c in common.NAMED if woke(rs[c]) not in (None, common.NAMED_APP[c])]
            false = [c for c in common.ORDER if c not in common.NAMED and woke(rs[c])]
            reruns = [c for c in common.ORDER if rs[c]["rerun"]]
            caught[build] = (right, false)
            md_rows.append(f"| {build} | {mic} | {listed(right)} | {listed(wrong)} | {listed(false)} | "
                           f"{', '.join(reruns) or 'none'} |")
            for c in common.ORDER:
                r = rs[c]
                rows.append({"build": build, "mic": mic, "id": c, "wake": r["wake"], "to": woke(r),
                             "segments": r["segments"], "pending": r["pending"], "rerun": r["rerun"],
                             "decided_s": r["decided_s"], "model_calls": r["model_calls"]})
        lost = [c for c in caught["base"][0] if c not in caught["branch"][0]]
        gained = [c for c in caught["branch"][0] if c not in caught["base"][0]]
        ok = not lost and not caught["branch"][1]
        verdict.append(f"- {mic}: false wakes on the branch {', '.join(caught['branch'][1]) or 'none'}; named lost "
                       f"{', '.join(lost) or 'none'}; named gained {', '.join(gained) or 'none'}: "
                       f"**{'meets' if ok else 'misses'}**.")
    (shipped.RAW / "name-close.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows))
    md = ["# Calling an app by a near-spelling of its name, on his clips",
          "",
          "The name wake mode (`shipped.sh name`: Brindle and Clock both running, one clip per voice-check call) on his",
          "40 padded clips, on the build before the near-spelling pass (base) and the build with it (branch).",
          "`name_close.py` scores both with shipped.py's reader; `raw/name-close.jsonl` holds the numbers.",
          "A clip wakes if any of its wake lines does; its app is its first wake's.",
          "",
          "The pass rule, fixed before the runs: on each mic, no clip but the six named (q01, q03, n01, n02, p01, b01)",
          "wakes on the branch, and every named clip the base caught, the branch catches for the same app. A named clip",
          "lost on the branch is rerun once on both builds and judged on the rerun. Gains are reported, not required.",
          "",
          "| Build | Mic | Right app on named (6) | Wrong app on named | Wakes on any other clip (14) | Rerun |",
          "|---|---|---|---|---|---|",
          *md_rows,
          "",
          "## The pass rule",
          "",
          *verdict]
    (common.HERE / "name-close.md").write_text("\n".join(md) + "\n")
    print("\n".join(md))


if __name__ == "__main__":
    main()
