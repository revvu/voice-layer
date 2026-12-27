"""Blind judge: score run 1's replies, one turn at a time, with every model's reply to it.

Run from experiments/:
    uv run python judge.py              # first judge, every turn -> raw/judge.jsonl
    uv run python judge.py --check 20   # second, fresh judge on 20 random replies -> raw/judge-check.jsonl
    uv run python judge.py --only s01-greeting --dry   # print one batch's prompt, call nothing

Each call is a fresh `claude -p --model opus` with no tools. It sees the rubric, the turn (and, for a
conversation, the user's earlier turns) and the replies shuffled under random ids. The id-to-model map is
written to raw/judge-map.json, which no judge sees.
"""

import argparse
import json
import random
import re
import secrets
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
RAW = HERE / "raw"


def replies_run1():
    """{prompt_id: {model: reply}} for run 1 of every bench file."""
    out = {}
    for f in sorted(RAW.glob("*.jsonl")):
        if f.name.startswith(("judge", "stt", "eos", "voice-start", "mlx-probe", "inapp")):
            continue
        for line in f.read_text().splitlines():
            r = json.loads(line)
            if r.get("run") == 1:
                out.setdefault(r["prompt_id"], {})[f"{r['runtime']}:{r['model']}"] = r["reply"]
    return out


def turn_context(prompts):
    ctx = {s["id"]: ([], s["text"]) for s in prompts["single"]}
    for c in prompts["conversations"]:
        earlier = []
        for t in c["turns"]:
            ctx[t["id"]] = (list(earlier), t["text"])
            earlier.append(t["text"])
    return ctx


def build_prompt(rubric, earlier, text, items):
    lines = [rubric, "", "## The turn to judge", ""]
    if earlier:
        lines.append("Earlier in this conversation the user said, in order (each reply answered them in turn):")
        lines += [f"- \"{e}\"" for e in earlier]
        lines.append("")
    lines += [f"The user now says: \"{text}\"", "", "## Replies (shuffled; ids are random)", ""]
    for rid, reply in items:
        lines.append(f"### {rid}\n{reply.strip() or '(empty reply)'}\n")
    lines.append("Score every reply above. Answer with a JSON array only, one object per reply, no other text.")
    return "\n".join(lines)


def call_judge(prompt):
    r = subprocess.run(["claude", "-p", "--model", "opus", "--tools", ""], input=prompt,
                       capture_output=True, text=True, timeout=600)
    m = re.search(r"\[.*\]", r.stdout, re.S)
    if not m:
        raise RuntimeError(f"no JSON in judge output: {r.stdout[:500]} {r.stderr[:500]}")
    return json.loads(m.group(0))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", type=int)
    ap.add_argument("--only")
    ap.add_argument("--dry", action="store_true")
    a = ap.parse_args()
    rubric = (HERE / "judge-rubric.md").read_text()
    prompts = json.loads((HERE / "prompts.json").read_text())
    ctx = turn_context(prompts)
    replies = replies_run1()
    rng = random.Random(20261127)

    if a.check:
        first = [json.loads(l) for l in (RAW / "judge.jsonl").read_text().splitlines()]
        idmap = json.loads((RAW / "judge-map.json").read_text())
        picked = rng.sample(first, a.check)
        batches = {}
        for p in picked:
            batches.setdefault(p["prompt_id"], []).append(p["reply_id"])
        out_path = RAW / "judge-check.jsonl"
    else:
        idmap, batches = {}, {}
        for pid in ctx:
            if pid not in replies or (a.only and pid != a.only):
                continue
            ids = []
            for model in replies[pid]:
                rid = "r" + secrets.token_hex(3)
                idmap[rid] = {"prompt_id": pid, "model": model}
                ids.append(rid)
            rng.shuffle(ids)
            batches[pid] = ids
        out_path = RAW / "judge.jsonl"

    def job(pid):
        earlier, text = ctx[pid]
        items = [(rid, replies[pid][idmap[rid]["model"]]) for rid in batches[pid]]
        prompt = build_prompt(rubric, earlier, text, items)
        if a.dry:
            print(prompt)
            return []
        scores = call_judge(prompt)
        return [{"prompt_id": pid, "reply_id": s["reply_id"], "score": s["score"], "reason": s.get("reason", "")}
                for s in scores if s.get("reply_id") in batches[pid]]

    with ThreadPoolExecutor(6) as ex:
        results = list(ex.map(job, list(batches)))
    if a.dry:
        return
    if not a.check:
        (RAW / "judge-map.json").write_text(json.dumps(idmap, indent=1, sort_keys=True) + "\n")
    with open(out_path, "w") as f:
        for rows in results:
            for r in rows:
                f.write(json.dumps(r) + "\n")
    print(f"{sum(len(r) for r in results)} scores -> {out_path.name}")


if __name__ == "__main__":
    main()
