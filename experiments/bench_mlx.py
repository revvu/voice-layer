"""Time open models on MLX (mlx_lm.server) with the Swift bench.

Run from experiments/:
    uv run python bench_mlx.py                       # every model below, 3 runs of the turn set
    uv run python bench_mlx.py --models Llama-3.2-1B-Instruct-4bit --runs 1 --only s01-greeting --tag smoke

Per model it
  1. probes, in a separate process, the load time (load_s), download size and peak memory
     (mx.get_peak_memory over a load and one 120-token reply) -> raw/mlx-probe.jsonl;
  2. starts a fresh mlx_lm.server on port 8080, waits until it answers and the model has had
     time to load, then runs swift/voicebench (the first request is the cold one)
     -> raw/mlx-<model>.jsonl.
"""

import argparse
import json
import os
import subprocess
import sys
import time
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
PORT = 8080
MODELS = [
    "Qwen3.5-0.8B-4bit",
    "Qwen3.5-2B-4bit",
    "Qwen3.5-4B-4bit",
    "Llama-3.2-1B-Instruct-4bit",
    "Llama-3.2-3B-Instruct-4bit",
    "gemma-4-e2b-it-4bit",
    "gemma-4-e4b-it-4bit",
    "Phi-4-mini-instruct-4bit",
    "SmolLM3-3B-4bit",
    "Meta-Llama-3.1-8B-Instruct-4bit",
]

PROBE = r"""
import json, sys, time
import mlx.core as mx
from mlx_lm import load, generate
from mlx_lm.sample_utils import make_sampler
repo = sys.argv[1]
t0 = time.time()
model, tok = load(repo)
mx.eval(model.parameters())
load_s = time.time() - t0
system = open("system-prompt.txt").read().strip()
msgs = [{"role": "system", "content": system}, {"role": "user", "content": "Tell me a very short story about a cat who learns to fly."}]
try:
    prompt = tok.apply_chat_template(msgs, add_generation_prompt=True, enable_thinking=False)
except TypeError:
    prompt = tok.apply_chat_template(msgs, add_generation_prompt=True)
generate(model, tok, prompt, max_tokens=120, sampler=make_sampler(temp=0.7))
print(json.dumps({"load_s": load_s, "peak_gb": mx.get_peak_memory() / 1e9}))
"""


def snapshot_dir(repo: str) -> Path:
    base = Path.home() / ".cache/huggingface/hub" / ("models--" + repo.replace("/", "--")) / "snapshots"
    return next(base.iterdir())


def download_gb(repo: str) -> float:
    return sum(p.resolve().stat().st_size for p in snapshot_dir(repo).iterdir() if p.is_file()) / 1e9


def wait_ready(timeout=300) -> float:
    t0 = time.time()
    while time.time() - t0 < timeout:
        try:
            urllib.request.urlopen(f"http://127.0.0.1:{PORT}/v1/models", timeout=2).read()
            return time.time() - t0
        except Exception:
            time.sleep(0.25)
    raise RuntimeError("mlx_lm.server did not answer")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--models", nargs="*", default=MODELS)
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--only")
    ap.add_argument("--tag", default="")
    ap.add_argument("--skip-probe", action="store_true")
    a = ap.parse_args()
    import mlx_lm

    version = mlx_lm.__version__
    for name in a.models:
        repo = f"mlx-community/{name}"
        suffix = f"-{a.tag}" if a.tag else ""
        if not a.skip_probe:
            out = subprocess.run([sys.executable, "-c", PROBE, repo], cwd=HERE, capture_output=True, text=True)
            if out.returncode != 0:
                print(f"{name}: probe failed\n{out.stderr[-2000:]}", flush=True)
                continue
            probe = json.loads(out.stdout.strip().splitlines()[-1])
            row = {"model": repo, "runtime": "mlx", "runtime_version": version, "quant": "4bit",
                   "download_gb": round(download_gb(repo), 3), **probe,
                   "date": datetime.now(timezone.utc).isoformat()}
            with open(HERE / f"raw/mlx-probe{suffix}.jsonl", "a") as f:
                f.write(json.dumps(row) + "\n")
            print(f"{name}: {row}", flush=True)
            settle = probe["load_s"] + 2
        else:
            settle = 10
        server = subprocess.Popen(
            [sys.executable, "-m", "mlx_lm.server", "--model", repo, "--port", str(PORT), "--host", "127.0.0.1"],
            cwd=HERE, stdout=subprocess.DEVNULL, stderr=open(Path(os.environ.get("BENCH_OUT", "/tmp")) / f"server-{name}.log", "w"))
        try:
            wait_ready()
            time.sleep(settle)  # let the model finish loading, so the first request is cold but not loading
            cmd = [str(HERE / "swift/voicebench/.build/release/voicebench"), "openai",
                   "--base-url", f"http://127.0.0.1:{PORT}/v1", "--model", repo, "--runtime", "mlx",
                   "--runtime-version", f"mlx-lm {version}", "--quant", "4bit", "--runs", str(a.runs),
                   "--out", f"raw/mlx-{name}{suffix}.jsonl"]
            if a.only:
                cmd += ["--only", a.only]
            r = subprocess.run(cmd, cwd=HERE)
            print(f"{name}: voicebench exit {r.returncode}", flush=True)
        finally:
            server.terminate()
            server.wait()


if __name__ == "__main__":
    main()
