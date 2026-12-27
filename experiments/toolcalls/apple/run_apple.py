"""Runs the requests through Apple's own turn (appleturn), three tries each; raw lines share run.py's shape.

Run from experiments/:
  swift build -c release --package-path toolcalls/apple
  BRINDLE_CAL=/path/to/brindle-cal-adapter uv run python toolcalls/apple/run_apple.py [--only ID...] [--tries 3]

What it is for: Voice's AppleModel ignores the tool, so this asks whether Apple's model would use it if Voice wired it
up; harness "apple-own-turn" labels it as Apple's own turn, not Voice's. Why no library: it starts a process.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
TOOLCALLS = HERE.parent
EXP = TOOLCALLS.parent
sys.path.insert(0, str(TOOLCALLS))
import common  # noqa: E402

BIN = HERE / ".build/release/appleturn"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", nargs="*")
    ap.add_argument("--tries", type=int, default=3)
    ap.add_argument("--brindle-cal", default=os.environ.get("BRINDLE_CAL", ""))
    ap.add_argument("--out", default=str(TOOLCALLS / "raw" / "A-apple-foundation-own-turn.jsonl"))
    args = ap.parse_args()
    spec = common.requests()
    reqs = [r for r in spec["requests"] if not args.only or r["id"] in args.only]
    with tempfile.TemporaryDirectory() as d, open(args.out, "a") as f:
        scratch = Path(d)
        system = scratch / "system.txt"
        for req in reqs:
            app = spec["apps"][req["app"]]
            base = (EXP / "system-prompt.txt").read_text().rstrip("\n")
            system.write_text(base + f"\n\nYou can run {app['name']}'s command-line tool with run_app; use it when the "
                              "answer needs the app, then answer in one to three spoken sentences from what it printed.")
            command = "/bin/date" if req["app"] == "date" else str(TOOLCALLS / "brindle_cal.py")
            for t in range(1, args.tries + 1):
                store, log = scratch / "calendar.json", scratch / "calls.jsonl"
                log.unlink(missing_ok=True)
                started = dt.datetime.now()
                common.write_fixture(store, started.date())
                env = dict(os.environ, BRINDLE_STORE=str(store), BRINDLE_CAL=args.brindle_cal)
                try:
                    p = subprocess.run([str(BIN), "--name", app["name"], "--about", app["about"], "--command", command,
                                        "--system", str(system), "--text", req["text"], "--log", str(log)],
                                       capture_output=True, text=True, env=env, timeout=120)
                    out = json.loads(p.stdout.strip().splitlines()[-1]) if p.stdout.strip() else {"error": p.stderr[-400:]}
                    runaway = False
                except subprocess.TimeoutExpired:
                    out, runaway = {"error": "timed out"}, True
                calls = [json.loads(x) for x in log.read_text().splitlines()] if log.exists() else []
                tool_calls = [{"args": c["args"], "ran": c["ran"], "limited": c["limited"],
                               "exit_status": c.get("exit_status"), "stdout": c.get("stdout", "")}
                              for c in calls if c.get("args") is not None]
                malformed = [{"name": "run_app", "arguments": c.get("raw", "")} for c in calls if c.get("args") is None]
                turn = {"transcript": req["text"], "reply": out.get("reply") or None, "tool_calls": tool_calls,
                        "first_word_s": out.get("first_text_s"), "direct_s": out.get("first_text_s") if tool_calls else None,
                        "total_s": out.get("total_s"), "error": out.get("error")}
                row = {"request": req["id"], "kind": req["kind"], "app": req["app"], "arm": "A",
                       "model": "apple-foundation-own-turn", "try": t, "harness": "apple-own-turn",
                       "started": started.isoformat(timespec="seconds"), "date": started.date().isoformat(),
                       "hour": started.hour, "runaway": runaway, "exit": 0, "turn": turn, "errors": [],
                       "passes": [{"tools": True, "tool_calls": malformed, "text": ""}] if malformed else [],
                       "calendar_after": json.loads(store.read_text()) if req["app"] == "brindle" else None}
                f.write(json.dumps(row) + "\n")
                f.flush()
                print(f"{req['id']} try {t}: calls={[c['args'] for c in tool_calls]} err={out.get('error')} "
                      f"reply={(out.get('reply') or '')[:80]!r}", flush=True)


if __name__ == "__main__":
    main()
