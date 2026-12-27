"""Runs the tool-call requests through Voice's own turn (voice-check), one process per request and try.

Run from experiments/ (see README.md):
  uv run python toolcalls/run.py --model mlx-community/gemma-4-e4b-it-4bit --arm A

What it is for: each request is spoken from an audio file into voice-check, which runs the app's real turn
(transcription, the model with run_app offered, the command, its output back, the spoken answer). This script
renders the audio, writes the app's config for the arm, resets the scratch calendar before each turn, starts the
model's server on a port of its own, kills a turn still running 60 s after its audio, and writes one raw line per
turn. Why no evaluation library (Inspect AI, promptfoo, the Berkeley Function Calling Leaderboard): matching Voice's
exact turn is the point, so the turn is voice-check's and this script only drives it.

A small logging proxy sits between voice-check and the model's server, so the raw line also holds what the model
sent on each pass: calls whose arguments Voice could not read (which voice-check does not log) and calls written
as text that the server did not turn into calls.
"""

from __future__ import annotations

import argparse
import datetime as dt
import http.client
import json
import os
import shlex
import signal
import subprocess
import sys
import threading
import time
import wave
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
EXP = HERE.parent
REPO = EXP.parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(EXP))
import common  # noqa: E402

BUNDLE = REPO / "app/.build/Voice.app"
AUDIO = HERE / "audio"
APPS = HERE / "apps"
RAW = HERE / "raw"
SCRATCH = HERE / ".scratch"
RUNAWAY_S = 60
VOICE = "heart"


# ---------------------------------------------------------------- audio


def render(req: dict) -> Path:
    """The request spoken as render_audio.py renders clips: trimmed, then 1.0 s of silence."""
    from render_audio import SR, say

    out = AUDIO / f"{req['id']}.wav"
    if out.exists():
        return out
    AUDIO.mkdir(parents=True, exist_ok=True)
    x = np.concatenate([say(req["text"], VOICE), np.zeros(SR, dtype=np.float32)])
    with wave.open(str(out), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((np.clip(x, -1, 1) * 32767).astype(np.int16).tobytes())
    return out


def audio_seconds(path: Path) -> float:
    with wave.open(str(path)) as w:
        return w.getnframes() / w.getframerate()


# ---------------------------------------------------------------- apps


def config(app: str, arm: str, model: str, spec: dict, env: dict | None = None) -> Path:
    """The app's voice-layer.json for this arm, as HostApp.decode requires; written to apps/.

    With `env`, the command is a script in .scratch/ that sets those variables and runs it: an agent-link model's
    tool server is started by agentlinkd's Codex or Claude Code, not by voice-check, so voice-check's environment
    (the scratch calendar's BRINDLE_STORE) never reaches the command otherwise."""
    a = spec["apps"][app]
    about = a["about"]
    if arm == "B":
        about = about + " " + spec["arms"]["B_sentence"]
    command = "/bin/date" if app == "date" else str(HERE / "brindle_cal.py")
    if arm == "C":
        command = str(HERE / "split_args.py")
    if env:
        SCRATCH.mkdir(exist_ok=True)
        script = SCRATCH / f"env-{app}-{arm}-{os.getpid()}.sh"
        exports = "".join(f"export {k}={shlex.quote(v)}\n" for k, v in sorted(env.items()))
        script.write_text(f"#!/bin/sh\n{exports}exec {shlex.quote(command)} \"$@\"\n")
        script.chmod(0o755)
        command = str(script)
    # Voice's config loader takes version 2 or 3 now: one tool, named as the app's sample config names it (date) or as
    # the command it describes (brindle-cal), with the same command and about text the earlier version 1 file had.
    tool = "date" if app == "date" else "brindle-cal"
    cfg = {"version": 2, "name": a["name"], "tools": [{"name": tool, "command": command, "about": about}]}
    APPS.mkdir(exist_ok=True)
    path = APPS / f"{app}-{arm}.json"
    path.write_text(json.dumps(cfg, indent=2) + "\n")
    return path


def real_command(app: str) -> str:
    return "/bin/date" if app == "date" else str(HERE / "brindle_cal.py")


# ---------------------------------------------------------------- proxy


class Proxy:
    """Forwards chat/completions to the model's server, streaming, and keeps each pass: the request's message count
    and the response's text and tool calls as the server sent them."""

    def __init__(self, port: int, upstream: int):
        self.upstream = upstream
        self.passes: list[dict] = []
        self.lock = threading.Lock()
        proxy = self

        class Handler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, *a):
                pass

            def do_GET(self):
                self.forward("GET", None)

            def do_POST(self):
                body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
                self.forward("POST", body)

            def forward(self, method, body):
                conn = http.client.HTTPConnection("127.0.0.1", proxy.upstream, timeout=120)
                headers = {k: v for k, v in self.headers.items() if k.lower() not in ("host", "content-length")}
                if body is not None:
                    headers["Content-Length"] = str(len(body))
                try:
                    conn.request(method, self.path, body=body, headers=headers)
                    resp = conn.getresponse()
                except OSError as e:
                    self.send_response(502)
                    msg = str(e).encode()
                    self.send_header("Content-Length", str(len(msg)))
                    self.end_headers()
                    self.wfile.write(msg)
                    return
                self.send_response(resp.status)
                for k, v in resp.getheaders():
                    if k.lower() not in ("transfer-encoding", "content-length", "connection"):
                        self.send_header(k, v)
                self.send_header("Transfer-Encoding", "chunked")
                self.send_header("Connection", "close")
                self.end_headers()
                record = {"t": time.time(), "status": resp.status, "text": "", "tool_calls": {}, "raw_error": None}
                if body:
                    try:
                        req = json.loads(body)
                        record["messages"] = len(req.get("messages", []))
                        record["tools"] = bool(req.get("tools"))
                    except ValueError:
                        pass
                buf = b""
                try:
                    while True:
                        chunk = resp.read1(65536)
                        if not chunk:
                            break
                        self.wfile.write(b"%x\r\n%s\r\n" % (len(chunk), chunk))
                        self.wfile.flush()
                        buf += chunk
                        while b"\n" in buf:
                            line, buf = buf.split(b"\n", 1)
                            proxy.read_line(line.decode("utf-8", "replace"), record)
                    self.wfile.write(b"0\r\n\r\n")
                except (BrokenPipeError, ConnectionResetError):
                    record["raw_error"] = "client closed"
                finally:
                    conn.close()
                if method == "POST":
                    record["tool_calls"] = [record["tool_calls"][k] for k in sorted(record["tool_calls"])]
                    with proxy.lock:
                        proxy.passes.append(record)

        self.server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    @staticmethod
    def read_line(line: str, record: dict) -> None:
        if not line.startswith("data:"):
            return
        payload = line[5:].strip()
        if payload == "[DONE]":
            return
        try:
            obj = json.loads(payload)
        except ValueError:
            return
        if "error" in obj:
            record["raw_error"] = str(obj["error"])
        for ch in obj.get("choices", [])[:1]:
            delta = ch.get("delta", {})
            record["text"] += delta.get("content") or ""
            for n, tc in enumerate(delta.get("tool_calls") or []):
                i = tc.get("index", n)
                p = record["tool_calls"].setdefault(i, {"name": "", "arguments": ""})
                f = tc.get("function") or {}
                p["name"] += f.get("name") or ""
                p["arguments"] += f.get("arguments") or ""

    def take(self) -> list[dict]:
        with self.lock:
            out, self.passes = self.passes, []
        return out


# ---------------------------------------------------------------- server


def bundled_models(port: int, extra_rows: list[dict], bundle: Path) -> None:
    """Points the build's bundled models file (never the committed one) at the proxy, and adds candidate rows."""
    src = EXP / "models.json"
    data = json.loads(src.read_text())
    for m in data["models"]:
        if m.get("runtime") == "mlx":
            m["base_url"] = f"http://127.0.0.1:{port}/v1"
    known = {m["id"] for m in data["models"]}
    for row in extra_rows:
        if row["id"] not in known:
            r = {"runtime": "mlx", "where": "mac", "base_url": f"http://127.0.0.1:{port}/v1", "key": None,
                 "download_gb": None, "params_b": None, "first_word_s": None, "tokens_per_s": None, "quality": None,
                 "cost_month_usd": 0, "notes": "tool-call candidate, run build only"}
            r.update(row)
            data["models"].append(r)
    (bundle / "Contents/Resources/models.json").write_text(json.dumps(data, indent=2))


def start_server(model: str, port: int, python: str, log: Path) -> subprocess.Popen:
    env = dict(os.environ, HF_HUB_OFFLINE="1")
    exe = str(Path(python).parent / "mlx_lm.server")
    f = open(log, "a")
    p = subprocess.Popen([exe, "--model", model, "--port", str(port)], stdout=f, stderr=subprocess.STDOUT, env=env,
                         start_new_session=True)
    deadline = time.time() + 300
    while time.time() < deadline:
        if p.poll() is not None:
            raise SystemExit(f"server for {model} exited {p.returncode}; see {log}")
        try:
            c = http.client.HTTPConnection("127.0.0.1", port, timeout=2)
            c.request("GET", "/v1/models")
            if c.getresponse().status == 200:
                break
        except OSError:
            pass
        time.sleep(1)
    # Load the weights before the first timed turn.
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=300)
    c.request("POST", "/v1/chat/completions", body=json.dumps(
        {"model": model, "messages": [{"role": "user", "content": "Hi"}], "max_tokens": 4,
         "chat_template_kwargs": {"enable_thinking": False}}), headers={"Content-Type": "application/json"})
    status = c.getresponse()
    status.read()
    if status.status != 200:
        raise SystemExit(f"server for {model} answered {status.status} on warm-up; see {log}")
    return p


def stop(p: subprocess.Popen | None) -> None:
    if p and p.poll() is None:
        os.killpg(p.pid, signal.SIGTERM)
        try:
            p.wait(10)
        except subprocess.TimeoutExpired:
            os.killpg(p.pid, signal.SIGKILL)


# ---------------------------------------------------------------- one turn


def turn(req: dict, arm: str, model: str, try_n: int, spec: dict, proxy: Proxy | None, brindle_cal: str,
         bundle: Path = BUNDLE) -> dict:
    wav = render(req)
    app = req["app"]
    SCRATCH.mkdir(exist_ok=True)
    store = SCRATCH / f"calendar-{arm}-{os.getpid()}.json"  # parallel lanes never share a calendar
    tool_env = {"BRINDLE_STORE": str(store), "BRINDLE_CAL": brindle_cal, "SPLIT_TARGET": real_command(app)}
    cfg = config(app, arm, model, spec, tool_env if model.startswith("agent-link/") else None)
    started = dt.datetime.now()
    common.write_fixture(store, started.date())
    env = dict(os.environ, **tool_env)
    if proxy:
        proxy.take()
    cmd = [str(bundle / "Contents/MacOS/voice-check"), "--host-app", str(cfg), "--model", model, "--audio", str(wav)]
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env, cwd=str(REPO / "app"),
                         start_new_session=True)
    lines: list[str] = []
    ready_at: list[float] = []

    def read():
        for line in p.stdout:
            lines.append(line)
            if '"event":"ready"' in line.replace(" ", "") and not ready_at:
                ready_at.append(time.time())

    reader = threading.Thread(target=read, daemon=True)
    reader.start()
    runaway = False
    t0 = time.time()
    while p.poll() is None:
        time.sleep(0.1)
        if not ready_at and time.time() - t0 > 240:
            runaway = True
            break
        if ready_at and time.time() - ready_at[0] > audio_seconds(wav) + RUNAWAY_S:
            runaway = True
            break
    if runaway:
        os.killpg(p.pid, signal.SIGKILL)
        p.wait()
    reader.join(5)
    stderr = p.stderr.read() if p.stderr else ""
    rows = []
    for line in lines:
        try:
            rows.append(json.loads(line))
        except ValueError:
            pass
    turn_row = next((r for r in rows if "transcript" in r), None)
    errors = [r for r in rows if r.get("event") == "error"]
    calendar_after = json.loads(store.read_text()) if app == "brindle" and store.exists() else None
    return {
        "request": req["id"], "kind": req["kind"], "app": app, "arm": arm, "model": model, "try": try_n,
        "started": started.isoformat(timespec="seconds"), "date": started.date().isoformat(),
        "hour": started.hour, "runaway": runaway, "exit": p.returncode,
        "turn": turn_row, "errors": errors, "stderr_tail": stderr[-600:] if not turn_row else "",
        "passes": proxy.take() if proxy else [], "calendar_after": calendar_after,
    }


# ---------------------------------------------------------------- main


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", required=True)
    ap.add_argument("--arm", default="A", choices=["A", "B", "C"])
    ap.add_argument("--requests", default="requests.json")
    ap.add_argument("--only", nargs="*", help="request ids (default: all)")
    ap.add_argument("--tries", type=int, default=1)
    ap.add_argument("--tag", default="", help="suffix for the raw file name")
    ap.add_argument("--port", type=int, default=8095, help="the proxy's port; the server gets port + 1")
    ap.add_argument("--no-server", action="store_true", help="Apple's model: no server, no proxy")
    ap.add_argument("--brindle-cal", default=os.environ.get("BRINDLE_CAL", ""))
    ap.add_argument("--bundle", default=str(BUNDLE),
                    help="the Voice.app whose bundled models file this run rewrites; a parallel lane needs its own copy")
    ap.add_argument("--extra-row", action="append", default=[], help="JSON for a candidate's models row")
    args = ap.parse_args()
    if not args.brindle_cal:
        raise SystemExit("--brindle-cal or BRINDLE_CAL: the scratch calendar adapter (README.md)")
    spec = common.requests(args.requests)
    reqs = [r for r in spec["requests"] if not args.only or r["id"] in args.only]
    bundle = Path(args.bundle)
    bundled_models(args.port, [json.loads(r) for r in args.extra_row], bundle)
    RAW.mkdir(exist_ok=True)
    slug = args.model.split("/")[-1]
    out = RAW / f"{args.arm}-{slug}{('-' + args.tag) if args.tag else ''}.jsonl"
    server = proxy = None
    try:
        if not args.no_server:
            SCRATCH.mkdir(exist_ok=True)
            server = start_server(args.model, args.port + 1, sys.executable, SCRATCH / f"server-{slug}.log")
            proxy = Proxy(args.port, args.port + 1)
        with out.open("a") as f:
            for req in reqs:
                for t in range(1, args.tries + 1):
                    row = turn(req, args.arm, args.model, t, spec, proxy, args.brindle_cal, bundle)
                    f.write(json.dumps(row) + "\n")
                    f.flush()
                    tc = (row["turn"] or {}).get("tool_calls", [])
                    print(f"{req['id']} try {t}: {'RUNAWAY ' if row['runaway'] else ''}"
                          f"calls={[c['args'] for c in tc]} reply={((row['turn'] or {}).get('reply') or '')[:90]!r}",
                          flush=True)
    finally:
        if proxy:
            proxy.server.shutdown()
        stop(server)


if __name__ == "__main__":
    main()
