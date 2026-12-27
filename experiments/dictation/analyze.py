"""Score the dictation experiment and apply the pass rule in README.md: writes RESULTS.md and raw/summary.json.

Reads raw/*.jsonl (one line per clip per side), raw/run.json (what the run recorded about itself: versions,
settings, model sizes, the edge-step check, the rule's commit) and clips.json. Deterministic: a second run
leaves both outputs byte for byte the same.

Run from experiments/: uv run python dictation/analyze.py
"""

import json
import random
import re
import statistics
from pathlib import Path

import jiwer

HERE = Path(__file__).resolve().parent
RAW = HERE / "raw"
SEED = 20261202
RESAMPLES = 10_000
LINE = 1.0  # points: the pass line

REFERENCE = "osw"
# Sides in table order. Candidates are the Voice models a dictation build would run (with the edge steps);
# v3 without them is reported to show what the steps are worth, and is not judged.
SIDES = {
    "osw": "OpenSuperWhisper v0.15.5 (reference)",
    "v2-steps": "Voice: Parakeet v2 + edge steps",
    "v3-steps": "Voice: Parakeet v3 + edge steps",
    "ultra-steps": "Voice: Parakeet Ultra + edge steps",
    "v3-nosteps": "Voice: Parakeet v3, no edge steps",
}
CANDIDATES = ["v2-steps", "v3-steps", "ultra-steps"]


# Copied verbatim from experiments/analyze.py line 105: that file runs its whole analysis at import, so it
# cannot be imported, and another task (voice-model-recommendations) is changing it.
def norm(s):
    s = s.lower().replace("’", "'")
    s = re.sub(r"[^a-z0-9' ]+", " ", s)
    return re.sub(r"\s+", " ", s).strip()


# P keeps case and punctuation. jiwer's stock transforms cannot express it: RemovePunctuation strips
# punctuation rather than keeping it as tokens, so one regex first puts spaces around every punctuation mark
# (anything not a letter, digit, underscore, apostrophe or space), making each mark a word of its own.
# The apostrophe stays inside its word, so "I'll" is one token.
_PUNCT = re.compile(r"([^\w\s'])")
_P_TRANSFORM = jiwer.Compose([
    jiwer.Strip(),
    jiwer.RemoveMultipleSpaces(),
    jiwer.ReduceToListOfListOfWords(),
])


def punct_tokens(s: str) -> str:
    """The text P scores: case kept, punctuation marks as their own tokens, whitespace collapsed."""
    return _PUNCT.sub(r" \1 ", s)


def errors(ref: str, hyp: str, score: str) -> tuple[int, int]:
    """(substitutions + deletions + insertions, reference word count) for one clip under score W or P."""
    if score == "W":
        r, h = norm(ref), norm(hyp)
        if not h:  # jiwer refuses an empty hypothesis: every reference word is a deletion
            return len(r.split()), len(r.split())
        o = jiwer.process_words(r, h)
    else:
        r, h = punct_tokens(ref), punct_tokens(hyp)
        if not h.strip():
            n = len(_P_TRANSFORM(r)[0])
            return n, n
        o = jiwer.process_words(r, h, reference_transform=_P_TRANSFORM, hypothesis_transform=_P_TRANSFORM)
    n = o.hits + o.substitutions + o.deletions
    return o.substitutions + o.deletions + o.insertions, n


def percentile(xs: list[float], q: float) -> float:
    """Linear interpolation between closest ranks (numpy's default), q in [0, 100]."""
    xs = sorted(xs)
    k = (len(xs) - 1) * q / 100
    f = int(k)
    c = min(f + 1, len(xs) - 1)
    return xs[f] + (xs[c] - xs[f]) * (k - f)


def bootstrap(per_line: dict[str, dict[str, tuple[int, int]]], cand: str) -> tuple[float, float, float]:
    """(d, lo, hi): candidate minus reference word error in points, and the paired bootstrap's 95% range.

    per_line[line][side] = (errors, n) summed over the line's clips. Lines are resampled with replacement,
    RESAMPLES times, with a fresh random.Random(SEED), so every candidate sees the same resamples.
    """
    lines = sorted(per_line)
    def d(sample):
        n = sum(per_line[l][REFERENCE][1] for l in sample)
        e_c = sum(per_line[l][cand][0] for l in sample)
        e_r = sum(per_line[l][REFERENCE][0] for l in sample)
        return 100 * (e_c - e_r) / n
    rng = random.Random(SEED)
    ds = [d([lines[rng.randrange(len(lines))] for _ in lines]) for _ in range(RESAMPLES)]
    return d(lines), percentile(ds, 2.5), percentile(ds, 97.5)


def verdict(cands: list[dict]) -> tuple[str, str | None]:
    """The rule: ("build", pick), ("don't build", None) or ("too close", None).

    Each cand has name, W, lo_W, hi_W, lo_P, hi_P, median_latency. c passes if hi_W <= 1 and hi_P <= 1;
    c fails if lo_W > 1 or lo_P > 1. Build if any passes (the pick: lowest W, ties to the lower median
    latency); don't build if every one fails; otherwise too close.
    """
    passing = [c for c in cands if c["hi_W"] <= LINE and c["hi_P"] <= LINE]
    if passing:
        return "build", min(passing, key=lambda c: (c["W"], c["median_latency"]))["name"]
    if all(c["lo_W"] > LINE or c["lo_P"] > LINE for c in cands):
        return "don't build", None
    return "too close", None


def rows(path: Path) -> list[dict]:
    return [json.loads(l) for l in path.read_text().splitlines() if l.strip()]


def main():
    clips = {c["id"]: c for c in json.loads((HERE / "clips.json").read_text())["clips"]}
    run = json.loads((RAW / "run.json").read_text())
    by_side: dict[str, dict[str, dict]] = {s: {} for s in SIDES}
    errs: dict[str, list[dict]] = {s: [] for s in SIDES}
    all_ts = []
    for f in sorted(RAW.glob("*.jsonl")):
        for r in rows(f):
            side = r["side"]
            all_ts.append(r["ts"])
            if "error" in r or "clip_id" not in r:
                errs[side].append(r)
            else:
                by_side[side][r["clip_id"]] = r
    # A clip a side never wrote a line for counts as that side's error.
    for s in SIDES:
        seen = set(by_side[s]) | {r.get("clip_id") for r in errs[s]}
        errs[s] += [{"side": s, "clip_id": c, "error": "no line written"} for c in clips if c not in seen]
    scored = [c for c in clips if all(c in by_side[s] for s in SIDES)]
    dictation = [c for c in scored if clips[c]["kind"] == "dictation"]

    def per_line(ids, score):
        out: dict[str, dict[str, tuple[int, int]]] = {}
        for c in ids:
            line = out.setdefault(clips[c]["line"], {})
            for s in SIDES:
                e, n = errors(clips[c]["text"], by_side[s][c]["hyp"], score)
                pe, pn = line.get(s, (0, 0))
                line[s] = (pe + e, pn + n)
        return out

    W_lines, P_lines = per_line(scored, "W"), per_line(dictation, "P")

    def rate(lines, s):
        return 100 * sum(v[s][0] for v in lines.values()) / sum(v[s][1] for v in lines.values())

    sides = []
    for s, label in SIDES.items():
        lat = [by_side[s][c]["latency_s"] for c in scored]
        sides.append({"side": s, "label": label, "clips_scored": len(scored), "errors": len(errs[s]),
                      "W": round(rate(W_lines, s), 2), "P": round(rate(P_lines, s), 2),
                      "W_read": round(rate(per_line([c for c in scored if clips[c]["kind"] == "read"], "W"), s), 2),
                      "W_dictation": round(rate(per_line(dictation, "W"), s), 2),
                      "median_latency": round(statistics.median(lat), 3), "p90_latency": round(percentile(lat, 90), 3),
                      "model_mb": run["model_mb"][s]})
    by = {x["side"]: x for x in sides}
    cands = []
    for s in CANDIDATES + ["v3-nosteps"]:
        dW, loW, hiW = bootstrap(W_lines, s)
        dP, loP, hiP = bootstrap(P_lines, s)
        cands.append({"name": s, "W": by[s]["W"], "median_latency": by[s]["median_latency"],
                      "dW": round(dW, 2), "lo_W": round(loW, 2), "hi_W": round(hiW, 2),
                      "dP": round(dP, 2), "lo_P": round(loP, 2), "hi_P": round(hiP, 2)})
    judged = [c for c in cands if c["name"] in CANDIDATES]
    v, pick = verdict(judged)
    n_clips = len(clips)
    over5 = [s for s in SIDES if len(errs[s]) > 0.05 * n_clips]
    summary = {"verdict": v, "pick": pick, "clips_total": n_clips, "clips_scored": len(scored),
               "dictation_clips_scored": len(dictation), "lines_W": len(W_lines), "lines_P": len(P_lines),
               "sides": sides, "candidates": cands, "sides_over_5pct_errors": over5,
               "earliest_raw_ts": min(all_ts), "run": run}
    (RAW / "summary.json").write_text(json.dumps(summary, indent=1, ensure_ascii=False) + "\n")
    (HERE / "RESULTS.md").write_text(results_md(summary, errs, by_side, clips, scored))
    print(f"verdict: {v}" + (f" ({pick})" if pick else ""))


def fmt_range(d, lo, hi):
    return f"{d:+.2f} [{lo:+.2f}, {hi:+.2f}]"


def results_md(s, errs, by_side, clips, scored) -> str:
    run = s["run"]
    L = ["# Dictation against OpenSuperWhisper: results", ""]
    v = {"build": "**Build**", "don't build": "**Don't build**", "too close": "**Too close to call**"}[s["verdict"]]
    pick = f": {SIDES[s['pick']]}" if s["pick"] else ""
    L += [f"Verdict by the pass rule in README.md: {v}{pick}.", ""]
    L += [f"The rule was committed in `{run['rule_commit']}` at {run['rule_commit_time']}; "
          f"the earliest raw line was written at {s['earliest_raw_ts']}.", ""]
    ref_kind = run["reference"]
    L += [f"Reference: {ref_kind}.", ""]
    L += ["## Per side", "",
          f"{s['clips_scored']} clips scored of {s['clips_total']} ({s['dictation_clips_scored']} dictation clips, "
          f"{s['clips_scored'] - s['dictation_clips_scored']} read). W is word error on the words alone, over all scored clips; "
          "P keeps case and punctuation, over the dictation clips only. Word error is errors over reference words, pooled. "
          "Latency is warm, from the clip handed over to the text returned, on the server's Mac (Apple M1 Pro).", "",
          "| Side | Clips scored | Errors | W % | P % | W read % | W dictation % | Median latency s | p90 latency s | Model on disk MB |",
          "|---|---|---|---|---|---|---|---|---|---|"]
    for x in s["sides"]:
        L.append(f"| {x['label']} | {x['clips_scored']} | {x['errors']} | {x['W']:.2f} | {x['P']:.2f} | {x['W_read']:.2f} | "
                 f"{x['W_dictation']:.2f} | {x['median_latency']:.3f} | {x['p90_latency']:.3f} | {x['model_mb']} |")
    L += ["", "## Differences from the reference", "",
          f"Each difference is candidate minus reference word error in points, with its 95% range from a paired "
          f"bootstrap by text line ({RESAMPLES:,} resamples, seed {SEED}; {s['lines_W']} lines for W, {s['lines_P']} for P). "
          f"The line is +{LINE:.0f} point.", "",
          "| Candidate | dW [range] | dP [range] | By the rule |", "|---|---|---|---|"]
    for c in s["candidates"]:
        if c["name"] not in CANDIDATES:
            judged = "not judged (shows what the edge steps are worth)"
        elif c["hi_W"] <= LINE and c["hi_P"] <= LINE:
            judged = "passes"
        elif c["lo_W"] > LINE or c["lo_P"] > LINE:
            judged = "fails"
        else:
            judged = "too close"
        L.append(f"| {SIDES[c['name']]} | {fmt_range(c['dW'], c['lo_W'], c['hi_W'])} | "
                 f"{fmt_range(c['dP'], c['lo_P'], c['hi_P'])} | {judged} |")
    same = sum(by_side["v3-steps"][c]["hyp"] == by_side[REFERENCE][c]["hyp"] for c in scored)
    L += ["", f"Same text: Voice's v3 with the copied edge steps returned exactly the reference's text on {same} of "
          f"{len(scored)} scored clips. Same model and steps on both, so this measures the copied steps and the "
          "FluidAudio 0.18.3 to 0.18.4 gap together."]
    L += ["", "## What ran", ""]
    for k in ["osw_version", "osw_settings", "osw_fluidaudio", "voice_fluidaudio", "edge_steps_check", "native_build",
              "clips_note", "voices_note"]:
        L.append(f"- {run[k]}")
    L += ["", "## Error lines", ""]
    total = sum(len(e) for e in errs.values())
    if not total:
        L.append("None: every side transcribed every clip.")
    else:
        L.append(f"{total} error lines; their clips are left out of every side's score.")
        L.append("")
        for side, es in errs.items():
            for e in es:
                L.append(f"- {side}, {e.get('clip_id', '(whole run)')}: {e['error']}")
    if s["sides_over_5pct_errors"]:
        L += ["", f"Sides erring on more than 5% of clips (a Stop if): {', '.join(s['sides_over_5pct_errors'])}."]
    # The clips where the reference and the best candidate differ, for a reader who wants to see the slips.
    best = s["pick"] or min((c for c in s["candidates"] if c["name"] in CANDIDATES), key=lambda c: c["W"])["name"]
    diffs = [c for c in scored if norm(by_side[REFERENCE][c]["hyp"]) != norm(by_side[best][c]["hyp"])]
    L += ["", f"## Where the reference and {SIDES[best]} differ in words ({len(diffs)} clips)", "",
          "| Clip | Reference text | OpenSuperWhisper | Voice |", "|---|---|---|---|"]
    cell = lambda t: t.replace("|", "\\|")
    for c in diffs:
        L.append(f"| {c} | {cell(clips[c]['text'])} | {cell(by_side[REFERENCE][c]['hyp'])} | {cell(by_side[best][c]['hyp'])} |")
    return "\n".join(L) + "\n"


if __name__ == "__main__":
    main()
