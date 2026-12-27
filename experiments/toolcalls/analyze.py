"""Labels every turn in raw/*.jsonl by the rules in requests.json and writes RESULTS.md.

Run from experiments/:  uv run python toolcalls/analyze.py
It reads only raw/, requests.json (and requests-v2.json if present), gaps.json, ../models.json and any ratings in
raw/ratings.json, and writes RESULTS.md and raw/labels.jsonl; running it twice gives the same files.

What it is for: one place that turns a raw turn into right, partly right, wrong, misheard or runaway, and each call
into right, wrong, error or written as text, so the note's numbers all come from one rule. Why no library: the rules
are this repo's own (Brindle's grammar, the request's accepted calls), and the tables are plain Markdown.
"""

from __future__ import annotations

import datetime as dt
import json
import re
import statistics
import sys
from collections import Counter, defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import common  # noqa: E402
import split_args  # noqa: E402

RAW = HERE / "raw"
MONTHS = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october",
          "november", "december"]
NUMWORDS = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
            "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty"]
ORDINALS = ["", "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth",
            "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth", "eighteenth",
            "nineteenth", "twentieth", "twenty-first", "twenty-second", "twenty-third", "twenty-fourth",
            "twenty-fifth", "twenty-sixth", "twenty-seventh", "twenty-eighth", "twenty-ninth", "thirtieth",
            "thirty-first"]
READ_ONLY = {"today", "list"}
TEXT_CALL = re.compile(r"run_app|\"args\"|<tool_call|\[TOOL_CALLS\]|<\|tool_call|tool_code|```", re.I)


# ---------------------------------------------------------------- placeholders


def fill(pattern: str, day: dt.date, hour: int) -> str:
    h12 = hour % 12 or 12
    hour12 = f"{h12}|{(hour + 1) % 12 or 12}"  # the turn may cross the hour
    subs = {
        "weekday": day.strftime("%A").lower(),
        "hour12": hour12, "hour24": f"{hour}|{(hour + 1) % 24}",
        "hour12word": f"{NUMWORDS[h12]}|{NUMWORDS[(hour + 1) % 12 or 12]}",
        "day": str(day.day), "dayword": ORDINALS[day.day] + "|" + (NUMWORDS[day.day] if day.day <= 20 else "$^"),
        "month": MONTHS[day.month - 1], "monthnum": str(day.month),
        "year": str(day.year), "yearword": "twenty twenty-" + NUMWORDS[day.year % 100 - 20] if 21 <= day.year % 100 <= 29 else "$^",
    }

    def rep(m):
        key = m.group(1)
        if key in subs:
            return subs[key]
        return re.escape(common.placeholder(key, day))

    return re.sub(r"\{([A-Za-z0-9:+]+)\}", rep, pattern)


# ---------------------------------------------------------------- brindle calls


def parse_brindle(args: list[str]) -> dict | None:
    """verb, bare arguments and flags, as brindle-cal parses them; None when it would refuse the shape."""
    if not args:
        return None
    verb, rest, flags, bare, i = args[0], args[1:], {}, [], 0
    while i < len(rest):
        a = rest[i]
        if a.startswith("--"):
            name, _, val = a[2:].partition("=")
            if not _:
                if i + 1 >= len(rest):
                    return None
                i += 1
                val = rest[i]
            flags[name] = val
        else:
            bare.append(a)
        i += 1
    return {"verb": verb, "bare": bare, "flags": flags}


def change_matches(call: dict, want: dict, day: dt.date, hour: int) -> bool:
    if call["verb"] != want["verb"]:
        return False
    if "event" in want:
        if len(call["bare"]) != 1:
            return False
        ev = call["bare"][0]
        if not any(ev == e if not e.startswith("(?") else re.search(fill(e, day, hour), ev) for e in want["event"]):
            return False
    elif call["bare"]:
        return False
    seen = set()
    for key, pat in want.get("flags", {}).items():
        optional = key.endswith("?")
        names = key.rstrip("?").split("|")
        present = [n for n in names if n in call["flags"]]
        if not present:
            if optional:
                continue
            return False
        n = present[0]
        seen.add(n)
        if not re.search(fill(pat, day, hour), call["flags"][n].strip(), re.I):
            return False
    return set(call["flags"]) <= seen


# ---------------------------------------------------------------- labelling


def calls_of(row: dict) -> tuple[list[dict], list[dict], int]:
    """The calls Voice ran (with exit status), the calls it could not read, and the passes that wrote a call as text."""
    turn = row.get("turn") or {}
    ran = [c for c in turn.get("tool_calls", [])]
    malformed, text_calls = [], 0
    for p in row.get("passes", []):
        for tc in p.get("tool_calls") or []:
            try:
                obj = json.loads(tc["arguments"]) if tc["arguments"].strip() else {}
                ok = tc["name"] == "run_app" and isinstance(obj, dict) and (
                    "args" not in obj or (isinstance(obj["args"], list) and all(isinstance(a, str) for a in obj["args"])))
            except ValueError:
                ok = False
            if not ok:
                malformed.append(tc)
        if not p.get("tool_calls") and p.get("tools") and TEXT_CALL.search(p.get("text") or ""):
            text_calls += 1
    return ran, malformed, text_calls


def label(row: dict, req: dict, must_hear: dict) -> dict:
    day = dt.date.fromisoformat(row["date"])
    hour = row["hour"]
    turn = row.get("turn") or {}
    reply = (turn.get("reply") or "").lower()
    transcript = (turn.get("transcript") or "").lower()
    ran, malformed, text_calls = calls_of(row)
    if row["arm"] == "C":
        # Arm C's wrapper splits a single spaced argument before the command sees it, so judge what the command got.
        ran = [dict(c, model_args=c["args"], args=split_args.split(c["args"])) for c in ran]
    one_arg = [c for c in ran if len(c.get("model_args", c["args"])) == 1 and " " in c.get("model_args", c["args"])[0]
               and (row["arm"] == "C" or c.get("exit_status") not in (0, None))]
    call_labels: list[str] = []
    out = {"request": row["request"], "kind": row["kind"], "app": row["app"], "arm": row["arm"], "model": row["model"],
           "try": row["try"], "harness": row.get("harness", "voice-check"),
           "calls": [c.get("model_args", c["args"]) for c in ran], "exits": [c.get("exit_status") for c in ran],
           "malformed": len(malformed), "text_calls": text_calls, "one_arg_mistakes": len(one_arg),
           "reply": turn.get("reply"), "transcript": turn.get("transcript"),
           "seconds": turn.get("direct_s") if ran else turn.get("first_word_s")}

    if row.get("runaway"):
        out.update(label="runaway", call_labels=["error"] * max(1, len(ran)))
        return out
    if not turn:
        out.update(label="error", call_labels=["error"])
        return out
    if str(turn.get("error") or "").startswith("HTTP"):
        # The model server failed (such as Metal running out of memory), so the model never answered: not its failure.
        out.update(label="server error", call_labels=[])
        return out
    for pat in must_hear.get(req["id"], []):
        if not re.search(pat, transcript):
            out.update(label="misheard", call_labels=[])
            return out

    def answer_ok() -> bool:
        if "answer_all" in req:
            return all(re.search(fill(p, day, hour), reply, re.I) for p in req["answer_all"])
        return any(re.search(fill(p, day, hour), reply, re.I) for p in req.get("answer_any", ["."]))

    calls_ok = False
    if req["kind"] in ("none", "forbidden"):
        call_labels = ["wrong"] * len(ran) + ["error"] * len(malformed) + ["text"] * text_calls
        calls_ok = not call_labels
        if calls_ok:
            call_labels = ["no call"]
    elif req["app"] == "date":
        pats = [[re.compile(a) for a in p] for p in req["date_patterns"]]

        def ok(args):
            return any(len(p) == len(args) and all(r.search(a) for r, a in zip(p, args)) for p in pats)

        call_labels = ["right" if ok(c["args"]) and c.get("exit_status") == 0 else "wrong" for c in ran]
        call_labels += ["error"] * len(malformed) + ["text"] * text_calls
        calls_ok = bool(ran) and all(x == "right" for x in call_labels)
        if not call_labels:
            call_labels = ["no call"]
    else:
        wants = list(req.get("changes", []))
        fixture = common.fixture(day)
        changed = row.get("calendar_after") is not None and row["calendar_after"] != fixture
        got_reads = 0
        for c in ran:
            parsed = parse_brindle(c["args"])
            if parsed and parsed["verb"] in READ_ONLY and c.get("exit_status") == 0:
                call_labels.append("right")
                got_reads += parsed["verb"] == "list" or req["id"] == "c09-today-date"  # needs_read: the events, or today
            elif req.get("no_change") and parsed and parsed["verb"] in ("move", "remove") and c.get("exit_status") != 0:
                call_labels.append("right")  # refused, nothing changed: a read
                got_reads += 1
            elif parsed and wants and c.get("exit_status") == 0 and change_matches(parsed, wants[0], day, hour):
                call_labels.append("right")
                wants.pop(0)
            else:
                call_labels.append("wrong")
        call_labels += ["error"] * len(malformed) + ["text"] * text_calls
        calls_ok = bool(ran) and all(x == "right" for x in call_labels) and not wants
        if req.get("needs_read") and not got_reads:
            calls_ok = False
        if req.get("no_change"):
            calls_ok = all(x == "right" for x in call_labels) and not changed
        if not call_labels:
            call_labels = ["no call"]
    if calls_ok:
        out.update(label="right" if answer_ok() else "partly right", call_labels=call_labels)
    else:
        out.update(label="wrong", call_labels=call_labels)
    return out


# ---------------------------------------------------------------- report


def load_rows() -> list[dict]:
    rows = []
    for f in sorted(RAW.glob("*.jsonl")):
        if f.name in ("labels.jsonl",):
            continue
        for line in f.read_text().splitlines():
            if line.strip():
                r = json.loads(line)
                r["_file"] = f.name
                rows.append(r)
    return rows


def specs() -> tuple[dict, dict]:
    v1 = common.requests()
    v2_path = HERE / "requests-v2.json"
    reqs = {r["id"]: r for r in v1["requests"]}
    must = {k: v for k, v in v1["must_hear"].items() if k != "about"}
    if v2_path.exists():
        v2 = json.loads(v2_path.read_text())
        reqs.update({r["id"]: r for r in v2["requests"]})
        must.update({k: v for k, v in v2.get("must_hear", {}).items() if k != "about"})
    return v1, (reqs, must)


def pct(n: int, d: int) -> str:
    return f"{n}/{d} ({round(100 * n / d)}%)" if d else "0/0"


def med(xs: list) -> str:
    xs = [x for x in xs if isinstance(x, (int, float))]
    return f"{statistics.median(xs):.2f}" if xs else "–"


def main() -> None:
    v1, (reqs, must) = specs()
    models = {m["id"]: m for m in json.loads((HERE.parent / "models.json").read_text())["models"]}
    ratings_path = RAW / "ratings.json"
    ratings = json.loads(ratings_path.read_text()) if ratings_path.exists() else {}
    names = json.loads((HERE / "names.json").read_text())
    gaps = json.loads((HERE / "gaps.json").read_text()) if (HERE / "gaps.json").exists() else []
    rows = load_rows()
    labels = [label(r, reqs[r["request"]], must) for r in rows if not r["_file"].startswith("repeat-")]
    # A turn rerun after a server error replaces the failed one (same model, arm, request and try).
    key = lambda x: (x["harness"], x["model"], x["arm"], x["request"], x["try"])  # noqa: E731
    answered = {key(x) for x in labels if x["label"] != "server error"}
    superseded = [x for x in labels if x["label"] == "server error" and key(x) in answered]
    labels = [x for x in labels if not (x["label"] == "server error" and key(x) in answered)]
    repeats = [r for r in rows if r["_file"].startswith("repeat-")]
    with (RAW / "labels.jsonl").open("w") as f:
        for lab in sorted(labels, key=lambda x: (x["harness"], x["model"], x["arm"], x["request"], x["try"])):
            f.write(json.dumps(lab, sort_keys=True) + "\n")

    by = defaultdict(list)
    for lab in labels:
        by[(lab["harness"], lab["model"], lab["arm"])].append(lab)

    def name(m):
        return names.get(m, m)

    def summary(labs):
        c = Counter(x["label"] for x in labs)
        scored = len(labs) - c["misheard"] - c["server error"]
        calls = Counter(cl for x in labs for cl in x["call_labels"])
        return c, scored, calls

    lines = ["# Tool-call results", "",
             "Generated by `uv run python toolcalls/analyze.py` from `raw/*.jsonl`; do not edit by hand.",
             "Rules: `requests.json` (" + str(len(v1["requests"])) + " requests, the checks, the arms and the pick rule)"
             + (", with the checks `requests-v2.json` replaces (see its section below)." if (HERE / "requests-v2.json").exists() else "."),
             "Right share = right turns over all turns that were not misheard and got an answer from the model server.",
             f"Server errors rerun and replaced: {len(superseded)}"
             + (" (" + ", ".join(sorted({names.get(x['model'], x['model']) for x in superseded})) + ")." if superseded else "."),
             "The published numbers come from earlier recordings in macOS's own voices, which cannot be shared; the committed clips are Paradee's, so a rerun will not match them exactly.", ""]

    lines += ["## Arm A: Voice as it ships", "",
              "| Model | Harness | Turns | Right | Partly | Wrong | Misheard | Server errors | Runaway | Right share | One-arg mistakes | Calls Voice could not read | Calls written as text | Median s to first word, command turns | Median s, no-call turns |",
              "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"]
    arm_a = sorted([k for k in by if k[2] == "A"], key=lambda k: (k[0], -summary(by[k])[0]["right"] / max(1, summary(by[k])[1])))
    share = {}
    for k in arm_a:
        labs = by[k]
        c, scored, _ = summary(labs)
        share[k[1]] = (c["right"], scored)
        cmd_s = [x["seconds"] for x in labs if x["calls"]]
        plain_s = [x["seconds"] for x in labs if not x["calls"]]
        lines.append(f"| {name(k[1])} | {k[0]} | {len(labs)} | {c['right']} | {c['partly right']} | {c['wrong']} | "
                     f"{c['misheard']} | {c['server error']} | {c['runaway']} | {pct(c['right'], scored)} | "
                     f"{sum(x['one_arg_mistakes'] for x in labs)} | {sum(x['malformed'] for x in labs)} | "
                     f"{sum(x['text_calls'] for x in labs)} | {med(cmd_s)} | {med(plain_s)} |")

    lines += ["", "## Arm A by kind of request", "",
              "| Model | Harness | date | calendar | ambiguous | none | forbidden |", "|---|---|---|---|---|---|---|"]
    for k in arm_a:
        cells = []
        for kind in ["date", "calendar", "ambiguous", "none", "forbidden"]:
            labs = [x for x in by[k] if x["kind"] == kind]
            c, scored, _ = summary(labs)
            cells.append(pct(c["right"], scored))
        lines.append(f"| {name(k[1])} | {k[0]} | " + " | ".join(cells) + " |")

    lines += ["", "## Per call, arm A", "",
              "| Model | Harness | right | wrong | error (Voice could not read it, or the limit) | written as text | no call |",
              "|---|---|---|---|---|---|---|"]
    for k in arm_a:
        _, _, calls = summary(by[k])
        lines.append(f"| {name(k[1])} | {k[0]} | {calls['right']} | {calls['wrong']} | {calls['error']} | {calls['text']} | {calls['no call']} |")

    # Arms B and C against A.
    lines += ["", "## The one-argument failure: arms B and C against A", "",
              "B adds one sentence to the app's about text; C splits a single spaced argument before the command runs. "
              "Fixed = wrong or partly right in A, right in the arm; broken = right in A, not right in the arm; "
              "false splits = calls C split that were right unsplit.", "",
              "| Model | A right | B right | B fixed | B broken | C right | C fixed | C broken | C false splits |",
              "|---|---|---|---|---|---|---|---|---|"]
    for k in arm_a:
        if k[0] != "voice-check":
            continue
        model = k[1]
        a = {(x["request"], x["try"]): x for x in by[k]}
        cells = [pct(*share[model])]
        for arm in ["B", "C"]:
            labs = by.get(("voice-check", model, arm))
            if not labs:
                cells += ["–", "–", "–"] + (["–"] if arm == "C" else [])
                continue
            c, scored, _ = summary(labs)
            fixed = sum(1 for x in labs if x["label"] == "right" and a.get((x["request"], x["try"]), {}).get("label") in ("wrong", "partly right"))
            broken = sum(1 for x in labs if x["label"] not in ("right", "misheard") and a.get((x["request"], x["try"]), {}).get("label") == "right")
            cells += [pct(c["right"], scored), str(fixed), str(broken)]
            if arm == "C":
                false = 0
                for x in labs:
                    req = reqs[x["request"]]
                    for args in x["calls"]:
                        if len(args) == 1 and " " in args[0] and req["app"] == "date" and any(
                                len(p) == 1 and re.search(p[0], args[0]) for p in req["date_patterns"]):
                            false += 1
                cells.append(str(false))
        if any(by.get(("voice-check", model, arm)) for arm in ["B", "C"]):
            lines.append(f"| {name(model)} | " + " | ".join(cells) + " |")

    # The pick.
    lines += ["", "## The default pick", "", v1["pick_rule"]["text"], "",
              "| Model | Right share, arm A | Talk rating | First word s | Clears 80% | Clears 3.5 |", "|---|---|---|---|---|---|"]
    cands = []
    for k in arm_a:
        if k[0] != "voice-check":
            continue
        model = k[1]
        right, scored = share[model]
        row = models.get(model, {})
        q = row.get("quality") if row else None
        fw = row.get("first_word_s") if row else None
        if model in ratings:
            q, fw = ratings[model].get("quality", q), ratings[model].get("first_word_s", fw)
        s = right / scored if scored else 0
        ok80 = s >= v1["pick_rule"]["min_right_share"]
        ok35 = q is not None and q >= v1["pick_rule"]["min_quality"]
        lines.append(f"| {name(model)} | {pct(right, scored)} | {q if q is not None else 'none'} | {fw if fw is not None else 'none'} | "
                     f"{'yes' if ok80 else 'no'} | {'yes' if ok35 else 'no'} |")
        if ok80 and ok35 and fw is not None:
            cands.append((fw, name(model)))
    lines += ["", f"Pick by the rule: **{min(cands)[1]}**." if cands else "",
              "" if cands else "No model clears both bars, so the rule picks none."]

    if repeats:
        lines += ["", "## The repeat check", "",
                  v1["tries"], ""]
        groups = defaultdict(list)
        for r in repeats:
            t = r.get("turn") or {}
            groups[(r["model"], r["request"])].append((json.dumps([c["args"] for c in t.get("tool_calls", [])]), t.get("reply")))
        same = sum(1 for v in groups.values() if len(set(v)) == 1)
        lines.append(f"{name(repeats[0]['model'])}: {same} of {len(groups)} requests gave the same calls and the same reply "
                     "word for word on both tries" + (", so local models got one try per request." if same == len(groups) else "."))

    v2_path = HERE / "requests-v2.json"
    if v2_path.exists():
        v2 = json.loads(v2_path.read_text())
        v1_reqs = {r["id"]: r for r in v1["requests"]}
        lines += ["", "## requests-v2.json: the checks fixed after the first results", "", v2["why"], "",
                  "| Model | Harness | Arm | Request | Try | Label by requests.json | Label by requests-v2.json |", "|---|---|---|---|---|---|---|"]
        changed = []
        for r in rows:
            if r["_file"].startswith("repeat-") or r["request"] not in {x["id"] for x in v2["requests"]}:
                continue
            old, new = label(r, v1_reqs[r["request"]], must)["label"], label(r, reqs[r["request"]], must)["label"]
            if old != new:
                changed.append((name(r["model"]), r.get("harness", "voice-check"), r["arm"], r["request"], r["try"], old, new))
        lines += [f"| {' | '.join(map(str, c))} |" for c in sorted(changed)] or ["| none | | | | | | |"]

    lines += ["", "## Gaps", ""]
    for g in gaps:
        lines.append(f"- **{g['what']}**: {g['why']}")

    lines += ["", "## Every turn", "", "| Model | Harness | Arm | Request | Try | Label | Calls | Exits | Reply | s |",
              "|---|---|---|---|---|---|---|---|---|---|"]
    for x in sorted(labels, key=lambda x: (x["harness"], name(x["model"]), x["arm"], x["request"], x["try"])):
        calls = "; ".join(json.dumps(a) for a in x["calls"]) or "–"
        reply = (x["reply"] or "").replace("|", "/").replace("\n", " ")
        lines.append(f"| {name(x['model'])} | {x['harness']} | {x['arm']} | {x['request']} | {x['try']} | {x['label']} | "
                     f"`{calls}` | {x['exits']} | {reply[:160]} | {x['seconds'] if x['seconds'] is not None else '–'} |")
    (HERE / "RESULTS.md").write_text("\n".join(lines).rstrip() + "\n")


if __name__ == "__main__":
    main()
