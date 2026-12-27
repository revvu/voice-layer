"""Runs the tool-call requests through Claude Code's own turn (claude -p), one try per request, as a labelled sample.

Run from experiments/:
  BRINDLE_CAL=/path/to/brindle-cal-adapter uv run python toolcalls/claude/run_claude.py --model haiku [--only ID...]

What it is for: Voice has no Claude path yet, so this measures Claude Code's turn, not Voice's: the request's text
(no audio), the flags the Voice Layer on Claude note measured, the base system prompt plus HostApp.systemPrompt's
sentence, and run_app offered over MCP (mcp_server.py) and nothing else. Raw lines share run.py's shape, with
harness "claude-code", so analyze.py labels them by the same rules. Why no library: it starts a process and reads
its stream-json.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
TOOLCALLS = HERE.parent
EXP = TOOLCALLS.parent
sys.path.insert(0, str(TOOLCALLS))
import common  # noqa: E402

FLAGS = ["--setting-sources", "", "--strict-mcp-config", "--effort", "low", "--output-format", "stream-json",
         "--verbose", "--include-partial-messages", "--no-session-persistence"]
HIDE_BUILTINS = ["--tools", ""]


def system_prompt(app_name: str) -> str:
    base = (EXP / "system-prompt.txt").read_text().rstrip("\n")
    return base + (f"\n\nYou can run {app_name}'s command-line tool with run_app; use it when the answer needs the app, "
                   "then answer in one to three spoken sentences from what it printed.")


def turn(req: dict, model: str, spec: dict, brindle_cal: str, tools_flag: list[str], scratch: Path) -> dict:
    app = spec["apps"][req["app"]]
    command = "/bin/date" if req["app"] == "date" else str(TOOLCALLS / "brindle_cal.py")
    store = scratch / "calendar.json"
    started = dt.datetime.now()
    common.write_fixture(store, started.date())
    log = scratch / "calls.jsonl"
    log.unlink(missing_ok=True)
    mcp_cfg = scratch / "mcp.json"
    mcp_cfg.write_text(json.dumps({"mcpServers": {"voice": {
        "command": "uv", "args": ["run", "--quiet", "--script", str(HERE / "mcp_server.py")],
        "env": {"VL_NAME": app["name"], "VL_ABOUT": app["about"], "VL_COMMAND": command, "VL_LOG": str(log),
                "BRINDLE_STORE": str(store), "BRINDLE_CAL": brindle_cal, "PATH": os.environ["PATH"]}}}}))
    env = {k: v for k, v in os.environ.items() if k != "ANTHROPIC_API_KEY"}
    env["MAX_THINKING_TOKENS"] = "0"
    cmd = ["claude", "-p", "--model", model, *FLAGS, *tools_flag, "--mcp-config", str(mcp_cfg),
           "--allowedTools", "mcp__voice__run_app", "--system-prompt", system_prompt(app["name"]), req["text"]]
    t0 = time.time()
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env, cwd=str(scratch / "empty"))
    first_text = None
    tool_names, result, events, init_tools = [], None, [], None
    for line in p.stdout:
        try:
            ev = json.loads(line)
        except ValueError:
            continue
        events.append(ev.get("type"))
        if ev.get("type") == "system" and ev.get("subtype") == "init":
            init_tools = ev.get("tools")
        if ev.get("type") == "stream_event":
            e = ev.get("event", {})
            if e.get("type") == "content_block_delta" and e.get("delta", {}).get("type") == "text_delta" and first_text is None:
                first_text = time.time() - t0
        if ev.get("type") == "assistant":
            for block in ev.get("message", {}).get("content", []):
                if block.get("type") == "tool_use":
                    tool_names.append(block.get("name"))
        if ev.get("type") == "result":
            result = ev
    try:
        p.wait(120)
    except subprocess.TimeoutExpired:
        p.kill()
    stderr = p.stderr.read()[-600:]
    calls = [json.loads(x) for x in log.read_text().splitlines()] if log.exists() else []
    reply = (result or {}).get("result")
    tool_calls = [{"args": c["args"], "ran": c.get("ran", False), "limited": c.get("limited", False),
                   "exit_status": c.get("exit_status"), "stdout": c.get("stdout", ""), "stderr": c.get("stderr", "")}
                  for c in calls]
    total = time.time() - t0
    turn_row = {"transcript": req["text"], "reply": reply, "tool_calls": tool_calls,
                "first_word_s": round(first_text, 3) if first_text else None,
                "direct_s": round(first_text, 3) if first_text and tool_calls else None, "total_s": round(total, 3),
                "tool_names": tool_names, "init_tools": init_tools,
                "is_error": (result or {}).get("is_error"), "usage": (result or {}).get("usage"),
                "result_subtype": (result or {}).get("subtype")}
    return {"request": req["id"], "kind": req["kind"], "app": req["app"], "arm": "A", "model": f"claude-{model}",
            "try": 1, "harness": "claude-code", "started": started.isoformat(timespec="seconds"),
            "date": started.date().isoformat(), "hour": started.hour, "runaway": False, "exit": p.returncode,
            "turn": turn_row if result else None, "errors": [], "stderr_tail": stderr if not result else "",
            "passes": [], "calendar_after": json.loads(store.read_text()) if req["app"] == "brindle" else None}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", required=True, choices=["haiku", "sonnet", "opus"])
    ap.add_argument("--only", nargs="*")
    ap.add_argument("--brindle-cal", default=os.environ.get("BRINDLE_CAL", ""))
    ap.add_argument("--builtins", choices=["tools-empty", "disallowed"], default="tools-empty",
                    help="how built-in tools are hidden: --tools \"\" (default) or --disallowedTools for each")
    ap.add_argument("--out", default=None)
    args = ap.parse_args()
    spec = common.requests()
    reqs = [r for r in spec["requests"] if not args.only or r["id"] in args.only]
    tools_flag = HIDE_BUILTINS if args.builtins == "tools-empty" else [
        "--disallowedTools", "Bash,Read,Write,Edit,Glob,Grep,WebFetch,WebSearch,Task,Agent,NotebookEdit,TodoWrite,Skill"]
    out = Path(args.out) if args.out else TOOLCALLS / "raw" / f"A-claude-{args.model}.jsonl"
    with tempfile.TemporaryDirectory() as d:
        scratch = Path(d)
        (scratch / "empty").mkdir()
        with out.open("a") as f:
            for req in reqs:
                row = turn(req, args.model, spec, args.brindle_cal, tools_flag, scratch)
                f.write(json.dumps(row) + "\n")
                f.flush()
                t = row["turn"] or {}
                print(f"{req['id']}: calls={[c['args'] for c in t.get('tool_calls', [])]} "
                      f"reply={(t.get('reply') or row['stderr_tail'])[:90]!r}", flush=True)
                if row["turn"] is None and "limit" in row["stderr_tail"].lower():
                    print("usage limit: stopping", flush=True)
                    break


if __name__ == "__main__":
    main()
