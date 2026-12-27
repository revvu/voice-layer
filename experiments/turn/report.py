"""Builds RESULTS.md from the committed raw lines (raw/*.jsonl) and labels.json: uv run python report.py

The tables are computed here, never typed. The prose around them (FINDINGS, LOG_VERDICT) is written from the tables
and the code, and says where each claim comes from.
Why no library covers it: the tables are this bench's own; it is formatting over score.py.
"""

from __future__ import annotations

import json
from collections import defaultdict
from statistics import median

import common
import wake
from score import Seg, score_clip, summarise

RAW = common.HERE / "raw"
PRICE_IN = 42 / 1e9  # TypeSafe, dollars per input token (experiments/wake/RESULTS.md, typesafe.ai, 3 Dec 2026)
TAIL_S = common.TAIL_S


def load(name):
    p = RAW / name
    return [json.loads(line) for line in p.read_text().splitlines()] if p.exists() else []


def fmt(v, unit=" s"):
    return "–" if v is None else f"{v:.2f}{unit}"


def rtf(v):
    return "<0.0001" if v < 0.0001 else f"{v:.4f}"


def ids(xs):
    return ", ".join(xs) if xs else "none"


# --- Questions 1 and 2: is anyone speaking, have you finished -----------------------------------------------------

def detector_rows(labels):
    """{option label: {mic: {"lines": [...], "rtf":..., "error":...}}} in a stable order."""
    out = {}
    for r in load("detectors.jsonl") + load("smart-turn.jsonl"):
        if "error" in r:
            out.setdefault(r["option"], {"error": r["error"]})
            continue
        th = r["threshold"]
        key = f"{r['option']} @ {th:g}" + (" (tuned)" if r["tuned"] else "")
        out.setdefault(key, {}).setdefault(r["mic"], []).append(r)
    return out


def shipped_level_lines(mic):
    """voice-check's converse run as scored lines: only its first segment is reported, as start and end."""
    lines = []
    for r in load("shipped-converse.jsonl"):
        if r["mic"] != mic:
            continue
        segs = []
        if r["detected_start"] is not None:
            end = r["detected_end"]
            if end is not None and end > r["clip_s"]:  # ended only by voice-check's digital silence after the tail
                end = None
            segs = [[r["detected_start"], None if end is None else round(end - 0.7, 3), end]]
        lines.append({"id": r["id"], "segments": segs})
    return lines


def summarise_lines(lines, labels, mic):
    scores, b03 = {}, None
    unscored = []
    for line in lines:
        segs = [Seg(*s) for s in line["segments"]]
        if line["id"] == "b03-loop30":
            b03 = line
            continue
        if labels[(mic, line["id"])].get("fixed"):
            unscored.append(f"{line['id']} ({len(segs)})")
            continue
        scores[line["id"]] = score_clip(labels[(mic, line["id"])], segs)
    return summarise(scores), b03, unscored


def held(b03):
    if b03 is None:
        return "not run"
    segs = b03["segments"]
    if not segs:
        return "no turn"
    open_s = max(((s[2] if s[2] is not None else common.LOOP_S) - s[0]) for s in segs)
    never = any(s[2] is None for s in segs)
    return f"{len(segs)} turn(s), open {open_s:.1f} s" + (", **never ended**" if never else ", ended")


def q12_table(mic, labels):
    rows = ["| Option | Found | Missed | False turns | Start lag (median) | End delay median / max | Never ended | "
            "Early cuts | b03 looped 30 s | Speed (RTF) |", "|---|---|---|---|---|---|---|---|---|---|"]
    entries = [("**shipped app path** (voice-check, level -45 dBFS)", shipped_level_lines(mic), "real time")]
    for key, per in detector_rows(labels).items():
        if "error" in per:
            entries.append((key, None, per["error"]))
            continue
        if mic in per:
            entries.append((key, per[mic], rtf(per[mic][0]["rtf"])))
    for name, lines, speed in entries:
        if lines is None:
            rows.append(f"| {name} | not run: {speed} | | | | | | | | |")
            continue
        s, b03, unscored = summarise_lines(lines, labels, mic)
        rows.append(
            f"| {name} | {s.found}/{s.speech_clips} | {ids(s.missed)} | {s.false_turns} ({ids(s.false_on)}) | "
            f"{fmt(s.start_lag_median)} | {fmt(s.end_delay_median)} / {fmt(s.end_delay_max)} | "
            f"{len(s.never_ended)} ({ids(s.never_ended)}) | {s.early_cuts} ({ids(s.early_on)}) | {held(b03)} | {speed} |")
    return "\n".join(rows)


def unscored_note(mic, labels):
    fixed = [cid for cid in common.ORDER if labels[(mic, cid)].get("fixed")]
    if not fixed:
        return ""
    return (f"\nNot scored on this mic: {', '.join(fixed)}. His words there could not be located under the media "
            "(labels.json's `fixed`), so no option is scored on them; the raw lines keep their segments.\n")


# --- Per laptop clip: the shipped loudness line -------------------------------------------------------------------

def laptop_clip_table(labels):
    rows = ["| Clip | Kind | His speech (label) | Segment started | Segment ended | Shipped line's verdict |",
            "|---|---|---|---|---|---|"]
    for r in load("shipped-converse.jsonl"):
        if r["mic"] != "laptop":
            continue
        lab = labels.get(("laptop", r["id"]), {"kind": "noise", "start": None, "end": None})
        if r["id"] == "b03-loop30":
            lab = {"kind": "noise, looped 30 s", "start": None, "end": None}
        sp = "none" if lab["start"] is None else f"{lab['start']:.2f}–{lab['end']:.2f} s"
        if labels.get(("laptop", r["id"]), {}).get("fixed"):
            sp = "not locatable"
        st = "no" if r["detected_start"] is None else f"yes, at {r['detected_start']:.2f} s"
        end = r["detected_end"]
        if r["detected_start"] is None:
            en, verdict = "–", "never starts" if lab["start"] is not None or sp == "not locatable" else "correctly silent"
        elif end is None or end > r["clip_s"]:
            en, verdict = "no (only when voice-check's digital silence began)", "never ends in the room"
        else:
            en = f"yes, at {end:.2f} s"
            if lab["start"] is None and sp != "not locatable":
                verdict = "false turn"
            elif lab["end"] is not None and end < lab["end"] - 0.05:
                verdict = "cut him off mid-speech"
            else:
                verdict = "starts and ends"
        rows.append(f"| {r['id']} | {lab['kind']} | {sp} | {st} | {en} | {verdict} |")
    return "\n".join(rows)


# --- Question 3: is it meant for Voice ----------------------------------------------------------------------------

def wake_rows(labels):
    out = []
    for kind, label in (("name", "shipped name check"), ("jev", "Jev (shipped, very cheap API)")):
        for mic in common.MICS:
            rows = [r for r in load(f"shipped-{kind}.jsonl") if r["mic"] == mic]
            if rows:
                out.append((label, "default", mic, wake_summary(rows, labels, mic, kind)))
    kws = load("kws.jsonl")
    for th in sorted({r["threshold"] for r in kws}):
        tuned = any(r["tuned"] for r in kws if r["threshold"] == th)
        for mic in common.MICS:
            rows = [r for r in kws if r["threshold"] == th and r["mic"] == mic]
            out.append(("sherpa-onnx keyword spotter", f"threshold {th:g}" + (" (tuned)" if tuned else " (default)"),
                        mic, kws_summary(rows, labels, mic)))
    return out


def woke(r):
    return r.get("wake") in ("named", "not_open")


def wake_summary(rows, labels, mic, kind):
    by = {r["id"]: r for r in rows}
    s = wake.score({c: (wake.app_name(r.get("wake_app")) or "") if woke(r) else None for c, r in by.items()})
    named, unnamed = s["named"], s["unnamed"]
    decide = []
    for c in named + unnamed:
        r, lab = by[c], labels[(mic, c)]
        if r.get("decided_s") is not None and r.get("detected_end") is not None and lab["end"] is not None:
            decide.append(r["detected_end"] - lab["end"] + r["decided_s"])
    calls = [c for r in rows for c in (r.get("jev") or [])]
    cost = None
    if calls:
        tin = [c["tokens_in"] for c in calls if c.get("tokens_in")]
        cost = (f"{len(calls)} calls, {median(tin):.0f} input tokens median, "
                f"${sum(tin) * PRICE_IN / len(calls):.7f} a call" if tin else f"{len(calls)} calls, tokens not reported")
    segs = sum(r.get("segments") or 0 for r in rows)
    return {**s, "pending": [r["id"] for r in rows if r.get("pending")],
            "decide": median(decide) if decide else None, "cost": cost or "free (on the Mac)", "decisions": segs}


def kws_summary(rows, labels, mic):
    by = {r["id"]: r for r in rows}
    said = lambda c: [h[0].lower() for h in by[c]["hits"]]
    s = wake.score({c: (common.NAMED_APP.get(c) if common.NAMED_APP.get(c) in said(c) else said(c)[0]) if said(c)
                    else None for c in by})
    named = s["right"]  # the spotter wakes on a named clip only when it heard that clip's name
    decide = [by[c]["hits"][0][1] - labels[(mic, c)]["end"] for c in named if labels[(mic, c)]["end"] is not None]
    return {**s, "named": named, "missed_named": [c for c in common.NAMED if c not in named],
            "decide": median(decide) if decide else None, "cost": f"free (on the Mac), RTF {rtf(rows[0]['rtf'])}",
            "decisions": None}


def q3_table(labels):
    rows = ["| Method | Setting | Mic | Wakes on named (6) | Wakes on unnamed for-Voice (8) | False wakes, not for Voice (4) | "
            "False wakes, no speech (2) | Wrong app | Decided after his speech ends (median) | Cost and speed |",
            "|---|---|---|---|---|---|---|---|---|---|"]
    for method, setting, mic, s in wake_rows(labels):
        un = f"{len(s['unnamed'])} ({ids(s['unnamed'])})"
        if method == "shipped name check" or method.startswith("sherpa"):
            un += "; drops these by design"
        rows.append(
            f"| {method} | {setting} | {mic} | {len(s['named'])} (missed: {ids(s['missed_named'])}) | {un} | "
            f"{len(s['fnv'])} ({ids(s['fnv'])}) | {len(s['fns'])} ({ids(s['fns'])}) | {len(s['wrong'])} ({ids(s['wrong'])}) | "
            f"{fmt(s['decide'])} | {s['cost']} |")
    notes = [f"- {method}, {mic}: {ids(s['pending'])} still had a decision in its last room-sound trailer, so a later "
             "segment of it may be missing." for method, setting, mic, s in wake_rows(labels) if s.get("pending")]
    jev = load("shipped-jev.jsonl")
    for mic in common.MICS:
        first = {r["id"]: r["jev"][0]["addressed"] for r in jev if r["mic"] == mic and r.get("jev")
                 and r["jev"][0].get("addressed") is not None}
        if first:
            span = lambda cs: (f"{min(first[c] for c in cs if c in first):.2f} to "
                               f"{max(first[c] for c in cs if c in first):.2f}") if any(c in first for c in cs) else "–"
            fv = [c for c in common.NAMED + common.UNNAMED if c in first]
            notes.append(f"- Jev's first answer to \"said to Voice Layer?\", {mic}: for-Voice clips {span(fv)} "
                         f"({sum(first[c] >= 0.5 for c in fv)} of {len(fv)} at 0.5 or more), not-for-Voice clips "
                         f"{span(common.NOT_FOR_VOICE)}, media alone {span(['b03'])}. A turn also needs its second "
                         "answer, an open app, at 0.5 or more; it said \"none\" on every for-Voice clip but "
                         f"{ids(sorted({r['id'] for r in jev if r['mic'] == mic and any(j['app'] != 'none' for j in r['jev'])}))}.")
    conv = load("shipped-converse.jsonl")
    for mic in common.MICS:
        named = [r for r in conv if r["mic"] == mic and "name_heard" in r]
        if named:
            heard = [r["id"] for r in named if r["name_heard"]]
            first = [r["id"] for r in named if r["name_first"]]
            notes.append(f"- The app's speech recogniser (Parakeet TDT 0.6B v2), {mic}: in the converse run it wrote the "
                         f"app's name for {len(heard)} of {len(named)} named clips ({ids(heard)}), as the first word "
                         f"for {len(first)} ({ids(first)}); the name check needs it first.")
    return "\n".join(rows + ([""] + notes if notes else []))


# --- Recommended pair: Smart Turn on Silero against Smart Turn on TEN, by his bar ------------------------------------

TEN_LICENCE = ("TEN VAD's licence is Apache-2.0 with Agora's conditions: deploy it \"solely for your benefit and the "
               "benefit of your direct End Users\", and not to compete with Agora (README.md's options table has the "
               "quote); fine for this personal project.")


def pair_bars(labels):
    """{(base, threshold): {mic: bar dict}} from raw/smart-turn.jsonl."""
    out = {}
    for r in load("smart-turn.jsonl"):
        if "error" in r:
            continue
        out.setdefault((r["base"], r["threshold"]), {}).setdefault(r["mic"], []).append(r)
    bars = {}
    for key, per in out.items():
        for mic, lines in per.items():
            s, b03, unscored = summarise_lines(lines, labels, mic)
            early = [c for c in s.early_on if c in common.PAUSE_CLIPS]
            b03_open = b03 is not None and any(seg[2] is None for seg in b03["segments"])
            bars.setdefault(key, {})[mic] = {
                "s": s, "found_all": s.found == s.speech_clips, "b03_open": b03_open,
                "b03": held(b03), "pause_cuts": early, "unscored": unscored,
                "calls": sum(r["calls"] for r in lines), "no": sum(r["no"] for r in lines),
                "fallback": sum(r["fallback_ends"] for r in lines),
                "fails": [f for f, bad in (("missed " + ids(s.missed), s.found < s.speech_clips),
                                           ("a turn still open at the end of the b03 loop", b03_open),
                                           ("early cuts on " + ids(early), bool(early))) if bad]}
    return bars


def pair_label(key):
    return f"smart-turn+{key[0]} @ {key[1]:g}"


def recommend_pair(bars):
    """Prep's rule: the pair that meets the bar on both mics; if both do, the shorter laptop median end delay, and
    within 0.1 s Silero; if neither does, the nearer one: fewer failed bar lines, then fewer failing clips, then the
    shorter laptop median end delay."""
    meets = [k for k, b in bars.items() if all(not m["fails"] for m in b.values())]
    lap = lambda k: bars[k]["laptop"]["s"].end_delay_median or 99.0
    if len(meets) == 1:
        return meets[0], "meets", []
    if len(meets) > 1:
        best = min(meets, key=lap)
        sil = next((k for k in meets if k[0] == "silero"), None)
        return (sil if sil and lap(sil) - lap(best) <= 0.1 else best), "both meet", []
    fails = lambda k: sum(len(m["fails"]) for m in bars[k].values())
    clips = lambda k: sum(len(m["pause_cuts"]) + len(m["s"].missed) + m["b03_open"] for m in bars[k].values())
    near = min(bars, key=lambda k: (fails(k), clips(k), lap(k)))
    return near, "neither meets", [k for k in bars if k != near]


def recommended_pair_section(labels):
    bars = pair_bars(labels)
    if not bars:
        return "Smart Turn did not run."
    rows = ["| Pair | Mic | Every scored clip found | No turn open at the end of the b03 30 s loop | No early cut on p01 to p04 | "
            "False turns | End delay median / max | Smart Turn calls | Its \"no\" answers | Ended by the 3 s fallback |",
            "|---|---|---|---|---|---|---|---|---|---|"]
    yes = lambda ok, why="": "yes" if ok else f"**no**{why}"
    for key in sorted(bars, key=lambda k: k[0] != "silero"):
        for mic in ("laptop", "airpods"):
            m = bars[key][mic]
            s = m["s"]
            rows.append(
                f"| {pair_label(key)} | {mic} | {yes(m['found_all'], ' (missed ' + ids(s.missed) + ')')} "
                f"({s.found}/{s.speech_clips}) | {yes(not m['b03_open'])} ({m['b03']}) | "
                f"{yes(not m['pause_cuts'], ' (' + ids(m['pause_cuts']) + ')')} | {s.false_turns} ({ids(s.false_on)}) | "
                f"{fmt(s.end_delay_median)} / {fmt(s.end_delay_max)} | {m['calls']} | {m['no']} | {m['fallback']} |")
    pick, how, others = recommend_pair(bars)
    other_early = [(pair_label(k), mic, m["s"].early_on) for k in bars for mic, m in bars[k].items()
                   if [c for c in m["s"].early_on if c not in common.PAUSE_CLIPS]]
    lines = rows + [
        "",
        "Laptop b01 and b02 are not scored (labels.json marks them `fixed`: his words could not be located under the "
        "media), so the laptop counts 16 speech clips and AirPods 18.",
        "Both pairs run the same code over the same padded clips: Smart Turn v3.2 pinned at revision "
        "f766f81d3c, asked once per silence at 0.2 s, \"finished\" above 0.5, and 3 s of silence ends a turn anyway. "
        "Only the detector underneath differs: Silero at 0.7 on its 32 ms chunks, TEN at 0.3 on its 16 ms hops.",
    ]
    if other_early:
        lines.append("Early cuts outside the pause clips, not on his bar but counted in the tables above: " +
                     "; ".join(f"{p} on {mic}: {ids([c for c in e if c not in common.PAUSE_CLIPS])}"
                               for p, mic, e in other_early) + ".")
    lines += ["", "**Recommendation.**"]
    if how == "neither meets":
        why = "; ".join(f"{pair_label(k)} fails on {mic}: {', '.join(m['fails'])}" for k in bars
                        for mic, m in bars[k].items() if m["fails"])
        lines.append(f"Neither pair meets the bar on both mics ({why}). "
                     f"The nearer one is **{pair_label(pick)}**: it fails fewer lines of the bar "
                     f"(the rule: fewer failed bar lines, then fewer failing clips, then the shorter laptop median end).")
    elif how == "both meet":
        lines.append(f"Both pairs meet the bar; **{pair_label(pick)}** by the laptop median end delay (Silero within 0.1 s).")
    else:
        lines.append(f"Only **{pair_label(pick)}** meets the bar on both mics.")
    lines += ["", TEN_LICENCE]
    return "\n".join(lines)


# --- Wake fixes: which app a turn goes to, under his naming-or-focusing rule ------------------------------------------

FIX_NAMES = {"A0": "Plain Parakeet TDT 0.6B v2 (the app's recogniser), whole clips: the baseline",
             "A1": "A1: Parakeet with FluidAudio's custom vocabulary (Brindle, Clock)",
             "A2-plain": "Apple SpeechAnalyzer + SpeechTranscriber (the app's other engine), no names",
             "A2": "A2: Apple SpeechAnalyzer + SpeechTranscriber, names as contextual strings",
             "A2-dictation": "A2 variant: Apple SpeechAnalyzer + DictationTranscriber, names as contextual strings"}
# Extra download on top of what the app already has, measured on the server on 5 Dec 2026 (du of the model folder).
EXTRA_DOWNLOAD = {"A0": "none", "A1": "99 MB (FluidInference/parakeet-ctc-110m-coreml, the CTC encoder and tokenizer)",
                  "A2-plain": "none beyond the system's speech assets", "A2": "none beyond the system's speech assets",
                  "A2-dictation": "none beyond the system's speech assets"}


def wake_fix_lines():
    return load("wake-fixes.jsonl")


def routed_table(lines, fix, note):
    rows = ["| Fix | Mic | Active app assumed | Right app on named (6) | Wrong app on named | Missed named | "
            "Wakes on unnamed for-Voice (8) | False wakes, not for Voice (4) | False wakes, no speech (2) |",
            "|---|---|---|---|---|---|---|---|---|"]
    for mic in common.MICS:
        for active in ("brindle", "clock"):
            ls = [r for r in lines if r["fix"] == fix and r["mic"] == mic and r["active"] == active]
            if not ls:
                continue
            s = wake.score({r["id"]: r["to"] for r in ls})
            rows.append(f"| {note} | {mic} | {active.title()} | {len(s['right'])} ({ids(s['right'])}) | "
                        f"{len(s['wrong'])} ({ids(s['wrong'])}) | {ids(s['missed_named'])} | "
                        f"{len(s['unnamed'])} ({ids(s['unnamed'])}) | {len(s['fnv'])} ({ids(s['fnv'])}) | "
                        f"{len(s['fns'])} ({ids(s['fns'])}) |")
    return "\n".join(rows)


def recogniser_summary(ls):
    named_first = [r["id"] for r in ls if r["id"] in common.NAMED and r["name_first"] == common.NAMED_APP[r["id"]]]
    named_any = [r["id"] for r in ls if r["id"] in common.NAMED and r["name_anywhere"] == common.NAMED_APP[r["id"]]
                 and r["jev_gate"]]
    false_first = [r["id"] for r in ls if r["name_first"] and not (r["id"] in common.NAMED and
                                                                    r["name_first"] == common.NAMED_APP[r["id"]])]
    false_any = [r["id"] for r in ls if r["name_anywhere"] and not (r["id"] in common.NAMED and
                                                                     r["name_anywhere"] == common.NAMED_APP[r["id"]])]
    gated_false_any = [c for c in false_any if next(r for r in ls if r["id"] == c)["jev_gate"]]
    audio = sum(r["audio_s"] for r in ls)
    return {"first": named_first, "any": named_any, "false_first": false_first, "false_any": false_any,
            "gated_false_any": gated_false_any, "silent": sum(r["words"] == 0 for r in ls if r["id"] in common.SPEECH),
            "rtf": sum(r["asr_s"] + r["rescore_s"] for r in ls) / audio if audio else 0.0}


def recogniser_table(lines):
    rows = ["| Recogniser | Mic | Name written first, named clips (6) | Name anywhere in a turn Jev scores 0.5 or more (6) | "
            "False names first | False names anywhere (of those, in a Jev-gated turn) | Speech clips with no words (18) | "
            "Speed (RTF) | Extra download |", "|---|---|---|---|---|---|---|---|---|"]
    for fix in FIX_NAMES:
        for mic in common.MICS:
            ls = [r for r in lines if r.get("fix") == fix and r["mic"] == mic]
            if not ls:
                continue
            if "error" in ls[0]:
                rows.append(f"| {FIX_NAMES[fix]} | {mic} | not run: {ls[0]['error']} | | | | | | |")
                continue
            s = recogniser_summary(ls)
            rows.append(f"| {FIX_NAMES[fix]} | {mic} | {len(s['first'])} ({ids(s['first'])}) | "
                        f"{len(s['any'])} ({ids(s['any'])}) | {len(s['false_first'])} ({ids(s['false_first'])}) | "
                        f"{len(s['false_any'])} ({ids(s['false_any'])}; gated: {ids(s['gated_false_any'])}) | "
                        f"{s['silent']} | {rtf(s['rtf'])} | {EXTRA_DOWNLOAD[fix]} |")
    return "\n".join(rows)


def b2_table(lines):
    b2 = [r for r in lines if r["fix"] == "B2"]
    if not b2:
        return ""
    rows = ["| Request | Mic | Jev's first answer 0.5 or more: named (6) | unnamed for-Voice (8) | not for Voice (4) | "
            "Calls | Cost |", "|---|---|---|---|---|---|---|"]
    for variant, label in (("as-app", "as the app sends it"), ("active-brindle", "with \"Active app: Brindle.\" before it")):
        ls = {r["id"]: r for r in b2 if r["variant"] == variant}
        hi = lambda group: [c for c in group if c in ls and (ls[c].get("addressed") or 0) >= wake.THRESHOLD]
        tin = [r["tokens_in"] for r in ls.values() if r.get("tokens_in")]
        rows.append(f"| {label} | laptop | {len(hi(common.NAMED))} ({ids(hi(common.NAMED))}) | "
                    f"{len(hi(common.UNNAMED))} ({ids(hi(common.UNNAMED))}) | "
                    f"{len(hi(common.NOT_FOR_VOICE))} ({ids(hi(common.NOT_FOR_VOICE))}) | {len(ls)} | "
                    f"${sum(tin) * PRICE_IN:.5f} ({median(tin):.0f} input tokens median) |")
    return "\n".join(rows)


WAKE_FIXES = common.HERE / "wake-fixes.md"


def wake_fixes_section():
    lines = wake_fix_lines()
    if not lines:
        return "Not run."
    parts = [
        "His rule: a turn goes to Voice when it is said to Voice, and to the app he last named or focused. "
        "The Dec 4 runs had Brindle and Clock open and neither in front, so each fix is scored twice, once with each "
        "as the active app. On a named clip only the app it names is right; on an unnamed for-Voice clip any open app "
        "is right, since it names none. wake.py holds the rule and the scoring (test_wake.py freezes it); "
        "wakefix.py makes `raw/wake-fixes.jsonl`.",
        "",
        "### B1: Jev's \"said to Voice?\" answer decides, and a turn that names no app goes to the active app",
        "",
        "Recomputed from the Dec 4 Jev answers (`raw/shipped-jev.jsonl`), no new calls: a turn goes to Voice when "
        "Jev's first answer is 0.5 or more; to the app Jev names if it names one, else to the active app. "
        "Its segments are the shipped loudness line's, so a clip that line never turned into a segment "
        "(laptop p04, s01, s02; AirPods s01, s02) cannot wake under B1 here.",
        "",
        routed_table(lines, "B1", "B1"),
        "",
        "### A: the recogniser given the open apps' names",
        "",
        "Each recogniser ran once on each whole clip (not the loudness line's segments, which is where the Dec 4 "
        "booleans came from), given the names exactly as the configs spell them. \"Name written first\" is what the "
        "shipped name check needs; \"name anywhere in a turn Jev scores 0.5 or more\" asks whether B1's gate would make "
        "the first-word guard unneeded. A false name is the name written on a clip where he did not say that name "
        "first (x03 says Brindle mid-sentence).",
        "",
        recogniser_table(lines),
        "",
        "### The combined row: A1's transcript, a named app becomes the active one, B1 for the rest",
        "",
        "A turn whose A1 transcript opens with an app's name goes to that app with no model call (the shipped name "
        "check); every other turn goes through B1.",
        "",
        routed_table(lines, "combined", "A1 + B1"),
        "",
        "The same with plain Parakeet's whole-clip transcript (A0) in place of A1's, so the vocabulary's own share shows:",
        "",
        routed_table(lines, "combined-plain", "A0 + B1"),
    ]
    b2 = b2_table(lines)
    if b2:
        parts += ["", "### B2: Jev told which app is active",
                  "",
                  "Run because B1 falls short on the laptop and its misses there are clips whose first answer was low. "
                  "A scratch copy of the app's Jev request (never app/), sent twice per laptop speech clip with the "
                  "whole-clip plain-Parakeet transcript as its text: once as the app sends it, once with a line naming "
                  "the active app first. One attempt each.", "", b2]
    parts += ["", WAKE_FIXES.read_text().strip() if WAKE_FIXES.exists() else ""]
    return "\n".join(parts)


FINDINGS = (common.HERE / "findings.md")
LOG_VERDICT = (common.HERE / "log-verdict.md")


def main():
    labels = common.labels()
    parts = [
        "# Turn detection on the author's own clips",
        "",
        "Made by `report.py` from `raw/*.jsonl` and `labels.json`; the tables are computed, never typed.",
        "README.md says how to run the bench, and names each option's version and licence.",
        "",
        FINDINGS.read_text().strip() if FINDINGS.exists() else "",
        "",
        "## How to read the tables",
        "",
        "- Every option ran on the same 40 clips, 20 through AirPods and 20 through the laptop's microphone, each "
        f"followed by {TAIL_S:.0f} s of that mic's own room sound (its z01 clip), so a turn ends, or fails to, as in "
        "the room.",
        "- Truth is labels.json: the first and last word of the script he read, from forced alignment, checked by eye.",
        "- Every detector goes through one copy of the app's end rule (0.3 s of voice starts a turn, 0.7 s without "
        "voice ends it), so the rows compare hearing, not timers. The shipped app path row is voice-check itself; the "
        "`level @ -45` row is the Python copy, and the parity test shows they agree to the frame.",
        "- **Found**: a turn overlaps his labelled speech. **False turns**: a turn on a clip with no speech of his "
        "(z01 room, b03 media), or wholly outside his speech. **Start lag**: turn start minus his first word. "
        "**End delay**: when the turn ended minus his last word; the pause rule alone puts it near 0.7 s. "
        "**Never ended**: the turn was still open at the end of the room-sound tail. **Early cuts**: a turn ended "
        "while he still had words to say (the pause clips p01 to p04 test this). **b03 looped 30 s**: background "
        "media alone for 30 s; does a turn start, and does it ever end.",
        "- A row marked tuned had one setting chosen on these same clips (fewest misses, false turns, early cuts "
        "and never-ended turns, then the shortest median end delay); it flatters itself.",
        "- Speed is the real-time factor on the server (an M1 Pro): processing time over audio time, one core, "
        "Python. The shipped path runs in real time inside the app.",
        "- The shipped app path reports only its first turn per clip, so its false turns and early cuts can only "
        "be undercounted.",
        "",
    ]
    for mic in common.MICS:
        parts += [f"## Is anyone speaking, and have you finished: {mic}", "", q12_table(mic, labels),
                  unscored_note(mic, labels), ""]
    parts += ["## The shipped loudness line on each laptop clip", "",
              "Clip times; from voice-check's converse run on the padded laptop clips (`raw/shipped-converse.jsonl`).",
              "", laptop_clip_table(labels), "",
              "## Is it meant for Voice", "",
              "Each clip runs through the app's own wake path (voice-check --wake, with apps named Brindle and Clock "
              "open; each clip in its own run, followed twice by the room clip, so every decision is filed under the "
              "clip it heard; a clip wakes if any of its segments does) or through the keyword spotter. Named clips: q01, q03, n01, n02, p01, b01 (n02 names Clock, the "
              "rest Brindle). Unnamed for-Voice clips: q02, n03, p02, p03, p04, s01, s02, b02. Not for Voice: x01 to "
              "x04 (x03 says Brindle mid-sentence). No speech: z01, b03. A clip the detector never turned into a "
              "segment cannot wake anything in the app's path, so its misses include the hearing misses above. "
              "Decided after his speech ends: from the app's own wake line (the decision's time after the detected "
              "end) plus the detected end's delay; for the keyword spotter, its first hit minus his last word "
              "(negative: it fired while he was still speaking, in 0.1 s steps).", "",
              q3_table(labels), "",
              "## Recommended pair", "",
              "His bar, from his Dec 5 answer: no clip missed, no turn held open by background media, no pause clip "
              "cut early. Each pair, against each line of it, per mic (laptop first: only it tests background media).",
              "", recommended_pair_section(labels), "",
              "## Wake fixes", "", wake_fixes_section(), "",
              "## Why the laptop log showed nothing", "",
              LOG_VERDICT.read_text().strip() if LOG_VERDICT.exists() else "", ""]
    (common.HERE / "RESULTS.md").write_text("\n".join(parts).replace("\n\n\n", "\n\n"))


if __name__ == "__main__":
    main()
