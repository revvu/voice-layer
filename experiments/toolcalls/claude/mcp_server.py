# /// script
# requires-python = ">=3.12"
# dependencies = ["mcp==1.*"]
# ///
"""Voice's one tool, run_app, offered to Claude Code over MCP, so Claude's turn sees what a Voice model sees.

What it is for: Voice has no Claude path yet; this measures Claude Code's own turn with Voice's tool: the same name,
description and schema (HostApp.tool), the same wrappers, output in Voice's layout (CommandResult.forModel), and a
fourth call answered "limit reached: answer now" (Conversation.callLimit 3). Why the MCP Python SDK: it is the
official server library; the rest is the run and a log line per call.

Environment: VL_NAME, VL_ABOUT, VL_COMMAND (the executable), VL_LOG (a JSONL file, one line per call); the command
inherits BRINDLE_STORE and BRINDLE_CAL.
"""

import json
import os
import subprocess
import time
from typing import Annotated

from mcp.server.fastmcp import FastMCP
from pydantic import Field

NAME = os.environ["VL_NAME"]
ABOUT = os.environ["VL_ABOUT"]
COMMAND = os.environ["VL_COMMAND"]
LOG = os.environ["VL_LOG"]
LIMIT = 3
PATH_PREFIX = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
calls = 0

mcp = FastMCP("voice")


def for_model(status, stdout: str, stderr: str) -> str:
    """CommandResult.forModel's layout: the exit status, stdout, then stderr."""
    return "\n".join(["exit status: " + (str(status) if status is not None else "none"), "stdout:", stdout[:4000],
                      "stderr:", stderr[:4000]])


@mcp.tool(name="run_app", description=f"Runs {NAME}'s command-line tool. {ABOUT}")
def run_app(args: Annotated[list[str], Field(description="The arguments after the command, one string each.")]) -> str:
    global calls
    entry = {"t": time.time(), "args": args}
    if calls >= LIMIT:
        entry.update(limited=True, ran=False)
        with open(LOG, "a") as f:
            f.write(json.dumps(entry) + "\n")
        return "limit reached: answer now"
    calls += 1
    env = dict(os.environ, PATH=PATH_PREFIX + ":" + os.environ.get("PATH", ""))
    start = time.time()
    try:
        p = subprocess.run([COMMAND, *args], capture_output=True, text=True, timeout=10, env=env)
        status, out, err = p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired:
        status, out, err = None, "", "timed out after 10 s and was stopped"
    entry.update(ran=True, limited=False, exit_status=status, stdout=out, stderr=err, run_s=round(time.time() - start, 3))
    with open(LOG, "a") as f:
        f.write(json.dumps(entry) + "\n")
    return for_model(status, out, err)


if __name__ == "__main__":
    mcp.run()
