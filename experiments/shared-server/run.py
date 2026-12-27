"""Does one mlx_lm.server serve several conversations without a copy of the model each?

Run from experiments/:
    uv run python shared-server/run.py              # 3 repeats of each order, a fresh server per run
    uv run python shared-server/run.py --summary    # recompute every figure in shared-server/README.md from raw/

The client is voicebench (swift/voicebench), so the request shape is the experiments' own:
each request carries its conversation's whole history. It plays prompts.json's two four-turn
conversations either one after another (--conversations sequential) or round robin by turn
(--conversations interleaved), each keeping its own history.

Per run it starts a fresh server on a free port, waits until the model is loaded (the
server's memory stops growing), samples the server's memory after load and after every
reply, then stops the server. Memory is the physical footprint (`footprint`), which counts
the model held in GPU memory, and the resident size (`ps -o rss=`) beside it.

raw/requests.jsonl: one line per reply (voicebench's row plus repeat and port).
raw/memory.jsonl:   one line per memory sample.
raw/machine.jsonl:  one line per invocation: the machine and other listening servers.
A rerun with --out DIR writes those files to DIR instead, so raw/ stays the record.
"""

import argparse
import json
import os
import re
import socket
import statistics
import subprocess
import sys
import tempfile
import time
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
EXPERIMENTS = HERE.parent
VOICEBENCH = EXPERIMENTS / "swift/voicebench/.build/release/voicebench"
ORDERS = ["sequential", "interleaved"]


def now():
    return datetime.now(timezone.utc).isoformat()


def default_model():
    return json.loads((EXPERIMENTS / "models.json").read_text())["default_model"]


def free_port(start=8090):
    """The first port from `start` that nothing listens on (lsof prints nothing)."""
    for port in range(start, start + 100):
        if port == 8080:
            continue
        out = subprocess.run(["lsof", "-nP", f"-iTCP:{port}", "-sTCP:LISTEN"], capture_output=True, text=True)
        if not out.stdout.strip():
            with socket.socket() as s:
                try:
                    s.bind(("127.0.0.1", port))
                except OSError:
                    continue
            return port
    raise RuntimeError("no free port")


def footprint_bytes(pid):
    out = subprocess.run(["footprint", "-f", "bytes", "--noCategories", "-p", str(pid)],
                         capture_output=True, text=True).stdout
    m = re.search(r"Footprint: (\d+) B", out)
    return int(m.group(1)) if m else None


def rss_bytes(pid):
    out = subprocess.run(["ps", "-o", "rss=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
    return int(out) * 1024 if out else None


def wait_loaded(port, pid, timeout=180):
    """Until the server answers and its footprint has stopped growing (the model loads in a
    background thread after the HTTP server starts)."""
    t0 = time.time()
    while True:
        if time.time() - t0 > timeout:
            raise RuntimeError("mlx_lm.server did not answer")
        try:
            urllib.request.urlopen(f"http://127.0.0.1:{port}/v1/models", timeout=2).read()
            break
        except Exception:
            time.sleep(0.25)
    last, steady = None, 0
    while time.time() - t0 < timeout:
        fp = footprint_bytes(pid)
        if fp and last and abs(fp - last) < 0.005 * last and fp > 1e9:
            steady += 1
            if steady >= 3:
                return time.time() - t0
        else:
            steady = 0
        last = fp
        time.sleep(1)
    raise RuntimeError("model did not finish loading")


def one_run(model, order, repeat, out_dir, log_dir):
    port = free_port()
    log = open(log_dir / f"server-{order}-{repeat}.log", "w")
    server = subprocess.Popen(
        [sys.executable, "-m", "mlx_lm.server", "--model", model, "--port", str(port), "--host", "127.0.0.1"],
        cwd=EXPERIMENTS, stdout=subprocess.DEVNULL, stderr=log, env={**os.environ, "HF_HUB_OFFLINE": "1"})
    mem = open(out_dir / "memory.jsonl", "a")

    def sample(point, n):
        row = {"order": order, "repeat": repeat, "port": port, "pid": server.pid, "point": point, "replies": n,
               "footprint_bytes": footprint_bytes(server.pid), "rss_bytes": rss_bytes(server.pid),
               "model": model, "date": now()}
        mem.write(json.dumps(row) + "\n")
        mem.flush()
        print(f"  {order} #{repeat} {point}: footprint {row['footprint_bytes'] / 1e9:.3f} GB", flush=True)

    try:
        load_s = wait_loaded(port, server.pid)
        print(f"{order} #{repeat}: server pid {server.pid} on {port}, loaded in {load_s:.1f} s", flush=True)
        sample("after-load", 0)
        import mlx_lm
        with tempfile.NamedTemporaryFile(suffix=".jsonl", delete=False) as tmp:
            tmp_path = Path(tmp.name)
        bench = subprocess.Popen(
            [str(VOICEBENCH), "openai", "--base-url", f"http://127.0.0.1:{port}/v1", "--model", model,
             "--runtime", "mlx", "--runtime-version", f"mlx-lm {mlx_lm.__version__}", "--quant", "4bit",
             "--runs", "1", "--conversations", order, "--out", str(tmp_path)],
            cwd=EXPERIMENTS, stdout=subprocess.PIPE, text=True)
        n = 0
        for line in bench.stdout:  # voicebench prints one line per reply, after writing its row
            n += 1
            sample(f"after-{line.split()[2].rstrip(':')}", n)
        if bench.wait() != 0:
            raise RuntimeError(f"voicebench exit {bench.returncode}")
        with open(out_dir / "requests.jsonl", "a") as f:
            for raw in tmp_path.read_text().splitlines():
                row = json.loads(raw)
                row.update(repeat=repeat, port=port)
                f.write(json.dumps(row, sort_keys=True) + "\n")
        tmp_path.unlink()
    finally:
        server.terminate()
        server.wait()
        mem.close()


def machine_row(model):
    listen = subprocess.run("lsof -nP -iTCP -sTCP:LISTEN | grep -i python", shell=True,
                            capture_output=True, text=True).stdout.strip().splitlines()
    hw = subprocess.run(["sysctl", "-n", "hw.model", "hw.memsize"], capture_output=True, text=True).stdout.split()
    return {"hw_model": hw[0], "memsize_bytes": int(hw[1]), "other_python_listeners": listen,
            "model": model, "date": now()}


# MARK: - Summary


def load(path):
    return [json.loads(l) for l in path.read_text().splitlines() if l.strip()] if path.exists() else []


def summary(raw):
    mem, req, machine = load(raw / "memory.jsonl"), load(raw / "requests.jsonl"), load(raw / "machine.jsonl")
    gb = lambda b: b / 1e9
    out = []
    if machine:
        m = machine[-1]
        out.append(f"Machine: {m['hw_model']}, {gb(m['memsize_bytes']):.1f} GB; model {m['model']}.")
        out.append(f"Other listening Python servers: {len(m['other_python_listeners'])} line(s): "
                   + "; ".join(sorted(set(m['other_python_listeners']))))
    runs = {}
    for r in mem:
        runs.setdefault((r["order"], r["repeat"]), []).append(r)
    loads = [s["footprint_bytes"] for rs in runs.values() for s in rs if s["point"] == "after-load"]
    load_med = statistics.median(loads)
    out.append(f"\nFootprint after load: median {gb(load_med):.3f} GB over {len(loads)} runs "
               f"(min {gb(min(loads)):.3f}, max {gb(max(loads)):.3f}).")
    growth = {}
    out.append("\n| Run | Order | Repeat | After load (GB) | After last reply (GB) | Growth (GB) | Peak growth (GB) |")
    out.append("|---|---|---|---|---|---|---|")
    for (order, repeat), rs in sorted(runs.items(), key=lambda kv: (ORDERS.index(kv[0][0]), kv[0][1])):
        rs.sort(key=lambda s: s["replies"])
        base, last = rs[0]["footprint_bytes"], rs[-1]["footprint_bytes"]
        peak = max(s["footprint_bytes"] for s in rs)
        growth.setdefault(order, []).append((last - base, peak - base))
        out.append(f"| {ORDERS.index(order) + 1} | {order} | {repeat} | {gb(base):.3f} | {gb(last):.3f} "
                   f"| {gb(last - base):+.3f} | {gb(peak - base):+.3f} |")
    for order in ORDERS:
        if order in growth:
            g = statistics.median(x for x, _ in growth[order])
            p = statistics.median(y for _, y in growth[order])
            out.append(f"\nRun {ORDERS.index(order) + 1} ({order}): median growth {gb(g):+.3f} GB "
                       f"({100 * g / load_med:+.1f}% of after-load), median peak growth {gb(p):+.3f} GB "
                       f"({100 * p / load_med:+.1f}%).")
    # Switching: turns 2-4 of each conversation. In run 1 each follows the same conversation's
    # previous turn; in run 2 each follows the other conversation's turn. Turn 1 starts a new
    # conversation in both orders (and the very first request is the cold one), so it is left out.
    ttft = {o: [r["ttft_s"] for r in req if r.get("order") == o and r["turn"] >= 2 and r["ttft_s"] is not None]
            for o in ORDERS}
    out.append("\n| Order | Turns | Replies | Median first token (s) | Min | Max |")
    out.append("|---|---|---|---|---|---|")
    for o in ORDERS:
        if ttft[o]:
            out.append(f"| {o} | 2-4 | {len(ttft[o])} | {statistics.median(ttft[o]):.3f} | {min(ttft[o]):.3f} "
                       f"| {max(ttft[o]):.3f} |")
    for o in ORDERS:
        for turn in (1, 2, 3, 4):
            xs = [r["ttft_s"] for r in req if r.get("order") == o and r["turn"] == turn]
            if xs:
                out.append(f"- {o}, turn {turn}: median first token {statistics.median(xs):.3f} s over {len(xs)}")
    if all(ttft[o] for o in ORDERS) and "interleaved" in growth:
        same, other = statistics.median(ttft["sequential"]), statistics.median(ttft["interleaved"])
        g2 = statistics.median(x for x, _ in growth["interleaved"])
        share = g2 / load_med
        mem_yes = share < 0.10
        switch = other - same
        out.append(f"\nAnswer: {'yes' if mem_yes else 'no'}: one server holds two conversations at once; "
                   f"they added {gb(g2):+.3f} GB to the {gb(load_med):.2f} GB loaded "
                   f"({100 * share:+.1f}%, bar 10%), and a turn after the other conversation started its reply "
                   f"in {other:.3f} s against {same:.3f} s after its own ({switch:+.3f} s, bar 0.5 s: "
                   f"{'matters' if switch > 0.5 else 'does not matter'}).")
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--summary", action="store_true")
    ap.add_argument("--repeats", type=int, default=3)
    ap.add_argument("--orders", nargs="*", default=ORDERS)
    ap.add_argument("--model", default=None)
    ap.add_argument("--out", help="a scratch folder for the raw files, so raw/ stays the record")
    a = ap.parse_args()
    raw = Path(a.out) if a.out else HERE / "raw"
    if a.summary:
        print(summary(raw))
        return
    raw.mkdir(parents=True, exist_ok=True)
    model = a.model or default_model()
    with open(raw / "machine.jsonl", "a") as f:
        f.write(json.dumps(machine_row(model)) + "\n")
    log_dir = Path(tempfile.mkdtemp(prefix="shared-server-logs-"))
    print(f"server logs in {log_dir}", flush=True)
    for order in a.orders:
        for repeat in range(1, a.repeats + 1):
            one_run(model, order, repeat, raw, log_dir)


if __name__ == "__main__":
    main()
