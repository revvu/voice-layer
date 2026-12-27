"""Recompute every figure from raw/: the tables in RESULTS.md and models.json.

Run from experiments/:  uv run python analyze.py

RESULTS.md keeps its prose by hand; the block between the `tables:start` and `tables:end` markers is
rewritten here, so every number in it traces to raw/. models.json is rewritten whole, from raw/ and
hosted.json (the researched hosted rows), with each row's tool score from the tool-call test's labels
(toolcalls/raw/labels.jsonl, written by toolcalls/analyze.py) and the two recommendations (recommend.py).
"""

import json
import re
import statistics as st
from pathlib import Path

import jiwer

import recommend

HERE = Path(__file__).resolve().parent
RAW = HERE / "raw"
MEASURED_ON = "Apple M1 Pro 16 GB, macOS 26.5.2, 2026-11-27"

# What the raw rows cannot say: display name, parameters in billions, licence.
META = {
    "apple-foundation": ("Apple Foundation Models", 3.0, "Apple macOS licence; about 3B parameters per Apple's 2025 tech report."),
    "mlx-community/Qwen3.5-0.8B-4bit": ("Qwen 3.5 0.8B", 0.8, "Apache-2.0."),
    "mlx-community/Qwen3.5-2B-4bit": ("Qwen 3.5 2B", 2.0, "Apache-2.0."),
    "mlx-community/Qwen3.5-4B-4bit": ("Qwen 3.5 4B", 4.0, "Apache-2.0."),
    "mlx-community/Llama-3.2-1B-Instruct-4bit": ("Llama 3.2 1B", 1.2, "Llama 3.2 Community License."),
    "mlx-community/Llama-3.2-3B-Instruct-4bit": ("Llama 3.2 3B", 3.2, "Llama 3.2 Community License."),
    "mlx-community/gemma-4-e2b-it-4bit": ("Gemma 4 E2B", 2.0, "Gemma Terms of Use. E2B: about 2B effective parameters (more stored)."),
    "mlx-community/gemma-4-e4b-it-4bit": ("Gemma 4 E4B", 4.0, "Gemma Terms of Use. E4B: about 4B effective parameters (more stored)."),
    "mlx-community/Phi-4-mini-instruct-4bit": ("Phi-4-mini", 3.8, "MIT."),
    "mlx-community/SmolLM3-3B-4bit": ("SmolLM3 3B", 3.0, "Apache-2.0."),
    "mlx-community/Meta-Llama-3.1-8B-Instruct-4bit": ("Llama 3.1 8B", 8.0, "Llama 3.1 Community License."),
}


def med(xs):
    xs = [x for x in xs if x is not None]
    return st.median(xs) if xs else None


def rows(path):
    return [json.loads(l) for l in path.read_text().splitlines() if l.strip()] if path.exists() else []


def f(x, d=2):
    return "–" if x is None else f"{x:.{d}f}"


# ---------------------------------------------------------------- voice start

voice = rows(RAW / "voice-start.jsonl")
write_start = med([r["start_s"] for r in voice if r.get("path") == "write_player"])
speak_start = med([r["start_s"] for r in voice if r.get("path") == "speak"])

# ---------------------------------------------------------------- judge

idmap = json.loads((RAW / "judge-map.json").read_text()) if (RAW / "judge-map.json").exists() else {}
judge = rows(RAW / "judge.jsonl")
scores = {}
for j in judge:
    m = idmap[j["reply_id"]]["model"]
    scores.setdefault(m, []).append(j["score"])
check = rows(RAW / "judge-check.jsonl")
first_by_id = {j["reply_id"]: j["score"] for j in judge}
agree = [abs(c["score"] - first_by_id[c["reply_id"]]) <= 1 for c in check if c["reply_id"] in first_by_id]
exact = [c["score"] == first_by_id[c["reply_id"]] for c in check if c["reply_id"] in first_by_id]

# ---------------------------------------------------------------- models

probes = {r["model"]: r for r in rows(RAW / "mlx-probe.jsonl")}
models = []
for path in sorted(RAW.glob("*.jsonl")):
    if not (path.name.startswith("mlx-") or path.name.startswith("apple-")) or path.name == "mlx-probe.jsonl":
        continue
    rs = rows(path)
    if not rs:
        continue
    model, runtime = rs[0]["model"], rs[0]["runtime"]
    warm = [r for r in rs if r["phase"] == "warm" and r["prompt_id"].startswith("s")]
    cold = next((r for r in rs if r["phase"] == "cold"), None)
    first_sentence = med([r["first_sentence_s"] for r in warm])
    probe = probes.get(model, {})
    q = scores.get(f"{runtime}:{model}")
    models.append({
        "model": model, "runtime": runtime, "runtime_version": rs[0]["runtime_version"],
        "name": META[model][0], "params_b": META[model][1], "licence": META[model][2],
        "n_warm": len(warm),
        "ttft_s": med([r["ttft_s"] for r in warm]),
        "first_sentence_s": first_sentence,
        "first_word_s": None if first_sentence is None else first_sentence + write_start,
        "cold_first_word_s": None if cold is None else cold["first_sentence_s"] + write_start,
        "p90_first_word_s": None if not warm else st.quantiles([r["first_sentence_s"] for r in warm], n=10)[-1] + write_start,
        "total_s": med([r["total_s"] for r in warm]),
        "tokens_per_s": med([r["tokens_per_s"] for r in warm]),
        "reply_tokens": med([r["reply_tokens"] for r in warm]),
        "load_s": probe.get("load_s"), "peak_gb": probe.get("peak_gb"),
        "download_gb": 0.0 if runtime == "apple" else probe.get("download_gb"),
        "quality": None if not q else round(sum(q) / len(q), 1), "n_scores": len(q or []),
    })
models.sort(key=lambda m: m["first_word_s"] or 99)

# ---------------------------------------------------------------- speech to text

def norm(s):
    s = s.lower().replace("’", "'")
    s = re.sub(r"[^a-z0-9' ]+", " ", s)
    return re.sub(r"\s+", " ", s).strip()


stt_rows = rows(RAW / "stt.jsonl")
stt = {}
for r in stt_rows:
    key = (r["engine"], r.get("model"))
    e = stt.setdefault(key, {"ok": [], "errors": []})
    (e["errors"] if "error" in r else e["ok"]).append(r)
stt_table = []
for (engine, model), e in stt.items():
    ok = [r for r in e["ok"] if r.get("kind") in ("turn", "hard")]
    wer = jiwer.wer([norm(r["ref"]) for r in ok], [norm(r["hyp"]) for r in ok]) if ok else None
    hard = [r for r in ok if r["kind"] == "hard"]
    wer_hard = jiwer.wer([norm(r["ref"]) for r in hard], [norm(r["hyp"]) for r in hard]) if hard else None
    stt_table.append({
        "engine": engine, "model": model, "n": len(ok), "errors": len(e["errors"]),
        "error": e["errors"][0]["error"] if e["errors"] and not ok else None,
        "wer": wer, "wer_hard": wer_hard, "latency_s": med([r["latency_s"] for r in ok]),
        "first_partial_s": med([r.get("first_partial_s") for r in ok]),
        "load_s": med([r.get("load_s") for r in ok]), "feed": ok[0]["feed"] if ok else "",
    })
stt_table.sort(key=lambda r: (r["latency_s"] is None, r["latency_s"] or 0))
measured = [s for s in stt_table if s["wer"] is not None and s["latency_s"] is not None]
frontier = [s for s in measured if not any(o is not s and o["wer"] <= s["wer"] and o["latency_s"] <= s["latency_s"]
                                           and (o["wer"] < s["wer"] or o["latency_s"] < s["latency_s"]) for o in measured)]
stt_default = min((s for s in measured if s["wer"] < 0.10), key=lambda s: s["latency_s"], default=None)


def stt_id(s):
    if not s["model"]:
        return s["engine"]
    m = s["model"].replace("openai_whisper-", "")
    return m if m.startswith(s["engine"]) else f"{s['engine']}-{m}"


STT_NAMES = {"speechanalyzer": "Apple SpeechAnalyzer", "sfspeech": "Apple SFSpeechRecognizer (on device)",
             "whisperkit": "WhisperKit", "parakeet": "Parakeet TDT 0.6B v2 (FluidAudio)"}
STT_DL = {"openai_whisper-tiny.en": 0.08, "openai_whisper-base.en": 0.15, "openai_whisper-small.en": 0.49,
          "openai_whisper-large-v3-v20240930_turbo": 1.6, "parakeet-tdt-0.6b-v2": 0.47}

# ---------------------------------------------------------------- end of speech

eos = {}
for r in rows(RAW / "eos.jsonl"):
    if "error" in r:
        eos.setdefault((r["method"], "error"), []).append(r)
        continue
    eos.setdefault((r["method"], r["param"]), []).append(r)
eos_table = []
for (method, param), rs in eos.items():
    if param == "error":
        eos_table.append({"method": method, "param": "", "error": rs[0]["error"]})
        continue
    normal = [r for r in rs if r["kind"] != "paused"]
    paused = [r for r in rs if r["kind"] == "paused"]
    eos_table.append({
        "method": method, "param": param,
        "delay_s": med([r["delay_s"] for r in normal]),
        "delay_max_s": max([r["delay_s"] for r in normal if r["delay_s"] is not None], default=None),
        "missed": sum(1 for r in normal if r["delay_s"] is None), "n": len(normal),
        "false_end_clips": sum(1 for r in paused if r.get("false_ends", 0) > 0), "n_paused": len(paused),
        "false_end_normal": sum(1 for r in normal if r.get("false_ends", 0) > 0),
    })

# ---------------------------------------------------------------- default pick

stt_lat = stt_default["latency_s"] if stt_default else 0.0
for m in models:
    m["whole_wait_s"] = None if m["first_word_s"] is None else stt_lat + m["first_word_s"]
good = [m for m in models if (m["quality"] or 0) >= 3.5 and m["first_word_s"] is not None]
if good:
    default, rule = min(good, key=lambda m: m["first_word_s"]), "lowest warm first word among models scoring at least 3.5"
else:
    within = [m for m in models if m["whole_wait_s"] is not None and m["whole_wait_s"] <= 3]
    if within:
        default, rule = max(within, key=lambda m: m["quality"] or 0), "no model reached 3.5; best quality within a 3 s whole wait"
    else:
        default, rule = min(models, key=lambda m: m["first_word_s"] or 99), "none within 3 s; the fastest"
fastest = min(models, key=lambda m: m["first_word_s"] or 99)
best_within = max((m for m in models if m["whole_wait_s"] is not None and m["whole_wait_s"] <= 3), key=lambda m: (m["quality"] or 0, -m["first_word_s"]), default=None)

# ---------------------------------------------------------------- models.json

hosted = json.loads((HERE / "hosted.json").read_text())


def model_row(m):
    if m["runtime"] == "apple":
        return {"id": "apple-foundation", "name": m["name"], "runtime": "apple", "where": "mac", "base_url": None, "key": None,
                "download_gb": 0, "params_b": m["params_b"], "first_word_s": round(m["first_word_s"], 2),
                "tokens_per_s": round(m["tokens_per_s"], 1) if m["tokens_per_s"] else None, "quality": m["quality"], "cost_month_usd": 0,
                "notes": (f"{m['licence']} FoundationModels LanguageModelSession.streamResponse; nothing to download. "
                          f"Cold first word {m['cold_first_word_s']:.2f} s. tokens_per_s counts reply tokens over the streamed snapshots, "
                          "which arrive in bursts, so it overstates the decode rate.")}
    name = m["model"].split("/")[1]
    return {"id": m["model"], "name": m["name"], "runtime": "mlx", "where": "mac", "base_url": "http://127.0.0.1:8080/v1", "key": None,
            "download_gb": round(m["download_gb"], 2), "params_b": m["params_b"], "first_word_s": round(m["first_word_s"], 2),
            "tokens_per_s": round(m["tokens_per_s"], 1), "quality": m["quality"], "cost_month_usd": 0,
            "notes": (f"Install and launch: cd experiments && uv sync && uv run mlx_lm.server --model {m['model']} --port 8080. "
                      f"{m['licence']} 4-bit MLX ({name}), mlx-lm {m['runtime_version'].split()[-1]}; thinking off via "
                      f"chat_template_kwargs enable_thinking=false. Cold first word {m['cold_first_word_s']:.2f} s, load {m['load_s']:.1f} s, "
                      f"peak memory {m['peak_gb']:.1f} GB{' (above 8 GB: may not fit his laptop)' if m['peak_gb'] > 8 else ''}.")}


def stt_row(s):
    return {"id": stt_id(s), "name": STT_NAMES[s["engine"]] + (f" {s['model'].replace('openai_whisper-', '')}" if s["engine"] == "whisperkit" else ""),
            "engine": s["engine"], "model": s["model"].replace("openai_whisper-", "") if s["engine"] == "whisperkit" else None,
            "download_gb": STT_DL.get(s["model"], 0), "wer": round(s["wer"], 3), "latency_s": round(s["latency_s"], 2),
            "notes": f"{s['feed']}. Word error on the 4 hard lines {s['wer_hard']:.1%}. Rendered Mac voices, not his voice."}


# The tool score and the two recommendations (recommend.py says what each means).
tool = recommend.tool_counts(HERE / "toolcalls" / "raw" / "labels.jsonl")
picked = json.loads((HERE / "recommended.json").read_text())
work_id, work_route = recommend.work_pick(picked["work_model"], tool)
default_id = model_row(default)["id"]


def scored(row):
    """The row with its tool score after its talk rating; null where the tool-call test did not run it."""
    out = {}
    for k, v in row.items():
        out[k] = v
        if k == "quality":
            out["tool_score"] = recommend.tool_score(tool, row["id"])
    return out


model_rows = [scored(r) for r in [model_row(m) for m in models] + hosted["rows"]]
by_id = {r["id"]: r for r in model_rows}
if work_id not in by_id:
    raise SystemExit(f"the work recommendation {work_id} has no row in hosted.json")

mj = {"version": 1, "measured_on": MEASURED_ON, "default_model": default_id,
      "start_model": hosted["start_model"],
      # The conversation recommendation is the default pick, written from the same value on purpose:
      # changing the default changes his conversation pick, so it is a visible decision here.
      "recommended": {"conversation": default_id, "work": work_id},
      "default_stt": stt_id(stt_default) if stt_default else None,
      "models": model_rows,
      "stt": [stt_row(s) for s in sorted(frontier, key=lambda s: s["latency_s"])]}
(HERE / "models.json").write_text(json.dumps(mj, indent=2) + "\n")

# ---------------------------------------------------------------- RESULTS.md tables

def share(row_id):
    """A row's tool score as the tool-call test prints it: "13/30 (43%)"."""
    right, n = tool.get(row_id, (0, 0))
    return f"{right}/{n} ({round(100 * right / n)}%)" if n else "not measured"


L = []
L.append("### The model table (warm medians over the 16 single turns, 3 runs each)\n")
L.append(f"First word = first sentence + the voice's warm start on the shipped path ({write_start:.3f} s). "
         f"Whole wait = default speech to text ({stt_lat:.2f} s) + first word. "
         "Tool score = the share of the tool-call test's requests the model got right in Voice as it ships "
         "(the Right share for arm A in [toolcalls/RESULTS.md](toolcalls/RESULTS.md)).\n")
L.append("| Model | Runtime | Licence | First token s | First sentence s | **First word s** | 90th pct first word s | Cold first word s | Whole wait s | Tokens/s | Reply tokens | Quality (1–5) | Tool score | Load s | Peak GB | Download GB |")
L.append("|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|")
for m in models:
    L.append(f"| {m['name']} | {m['runtime']} | {m['licence'].split(';')[0].removesuffix('.').split('. ')[0]} | {f(m['ttft_s'])} | {f(m['first_sentence_s'])} | **{f(m['first_word_s'])}** | {f(m['p90_first_word_s'])} | "
             f"{f(m['cold_first_word_s'])} | {f(m['whole_wait_s'])} | {f(m['tokens_per_s'], 0)} | {f(m['reply_tokens'], 0)} | {f(m['quality'], 1)} | {share(model_row(m)['id'])} | "
             f"{f(m['load_s'], 1)} | {f(m['peak_gb'], 1)} | {f(m['download_gb'], 2)} |")
L.append("")
L.append(f"Judge: {len(judge)} replies scored (run 1, one turn per batch). "
         f"Second judge on {len(check)} random replies: {sum(agree)}/{len(agree)} within one point, {sum(exact)}/{len(exact)} exact.\n")
L.append("### The default pick\n")
d = default
L.append(f"Rule applied: {rule}.\n")
L.append(f"**Default model: {d['name']}** ({model_row(d)['id']}), quality {f(d['quality'], 1)}: "
         f"{stt_lat:.2f} s speech to text + {d['first_sentence_s']:.2f} s first sentence + {write_start:.3f} s voice = **{d['whole_wait_s']:.2f} s**.\n")
L.append(f"Fastest (the picker's quick end): {fastest['name']}, first word {fastest['first_word_s']:.2f} s, quality {f(fastest['quality'], 1)}.  ")
if best_within:
    L.append(f"Best within a 3 s whole wait (the picker's quality end): {best_within['name']}, quality {f(best_within['quality'], 1)}, whole wait {best_within['whole_wait_s']:.2f} s.\n")
if stt_default:
    L.append(f"**Default speech to text: {stt_id(stt_default)}**, the lowest-latency engine with word error under 10%: "
             f"{stt_default['wer']:.1%} word error, {stt_default['latency_s']:.2f} s after the audio ends.\n")
L.append("### The two recommendations\n")
conv, work = by_id[default_id], by_id[work_id]
L.append("Both are the author's picks (Dec 2, 2026): Gemma for conversation, just talking, and Claude for work, running an app's tool. "
         "The picker labels the two rows; he still chooses one model, and nothing in Voice sets the model from a recommendation.\n")
L.append(f"**Recommended for conversation: {conv['name']}** ({default_id}), the default pick above: "
         f"quality {f(conv['quality'], 1)}, first word {conv['first_word_s']:.2f} s, tool score {share(default_id)}.\n")
route = (f"the author's answer decided between Haiku and Opus: \"{picked['answer']}\" ({picked['answered']})." if work_route == "answer" else
         "No answer from the author, so his default decided between Haiku and Opus: the one the tool-call test found right more often, Haiku on a tie.")
L.append(f"**Recommended for work (app tools): {work['name']}** ({work_id}), tool score {share(work_id)}, first word {work['first_word_s']:.2f} s. {route}\n")
L.append("The Claude rows' tool scores are Claude Code's turn: the same 30 requests and checks, with Claude Code and the app's one tool "
         "around the model in place of Voice's own turn.\n")
L.append("| Claude row | Tool score (Claude Code's turn) | First word s |")
L.append("|---|---|---|")
for r in hosted["rows"]:
    if r["runtime"] == "claude-code":
        L.append(f"| {r['name']} | {share(r['id'])} | {f(r['first_word_s'])} |")
L.append("")
L.append("The Codex rows run through agent-link on the ChatGPT plan, and their tool scores are Voice's own turn (voice-check), "
         "the same 30 requests and checks. Their first word is the median of ten plain spoken turns through voice-check.\n")
L.append("| Codex row | Tool score (Voice's turn) | First word s |")
L.append("|---|---|---|")
for r in hosted["rows"]:
    if r["id"].startswith("agent-link/codex/"):
        L.append(f"| {r['name']} | {share(r['id'])} | {f(r['first_word_s'])} |")
L.append("")
L.append("### Speech to text (Samantha and Daniel, 16 turns + 4 hard lines each)\n")
L.append("| Engine | Model | Clips | Word error | Word error, hard lines | Latency s (median) | First partial s | Load s | On frontier | How it was fed |")
L.append("|---|---|---|---|---|---|---|---|---|---|")
for s in stt_table:
    if s["wer"] is None:
        L.append(f"| {s['engine']} | {s['model'] or '–'} | 0 | – | – | – | – | – | – | failed: `{(s['error'] or '')[:160]}` |")
        continue
    L.append(f"| {s['engine']} | {s['model'] or '–'} | {s['n']} | {s['wer']:.1%} | {s['wer_hard']:.1%} | {f(s['latency_s'])} | {f(s['first_partial_s'])} | "
             f"{f(s['load_s'], 1)} | {'yes' if s in frontier else ''} | {s['feed']} |")
L.append("")
L.append("### End of speech (delay after the true end; false ends on the 10 paused clips)\n")
L.append("| Method | Setting | Median delay s | Max delay s | Missed | False ends (paused clips) | False ends (normal clips) |")
L.append("|---|---|---|---|---|---|---|")
for e in eos_table:
    if "error" in e:
        L.append(f"| {e['method']} | | – | – | – | – | failed: `{e['error'][:160]}` |")
        continue
    L.append(f"| {e['method']} | {e['param']} | {f(e['delay_s'])} | {f(e['delay_max_s'])} | {e['missed']}/{e['n']} | "
             f"{e['false_end_clips']}/{e['n_paused']} | {e['false_end_normal']}/{e['n']} |")
L.append("")
L.append("### The voice's start\n")
L.append(f"Warm `AVSpeechSynthesizer.write` → `AVAudioPlayerNode` start (first buffer scheduled): median **{write_start:.3f} s** over the 16 first sentences.  ")
L.append(f"Warm `speak` → `didStart` delegate: median {speak_start:.4f} s; that callback fires before audio is heard, so it is not comparable.\n")

res = HERE / "RESULTS.md"
text = res.read_text()
block = "<!-- tables:start (written by analyze.py) -->\n" + "\n".join(L) + "\n<!-- tables:end -->"
text = re.sub(r"<!-- tables:start.*?<!-- tables:end -->", lambda _: block, text, flags=re.S)
res.write_text(text)
print(json.dumps({"default": mj["default_model"], "recommended": mj["recommended"], "default_stt": mj["default_stt"],
                  "whole_wait_s": round(d["whole_wait_s"], 2), "rule": rule}, indent=1))
