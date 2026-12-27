"""The tool score and the two recommendations, for analyze.py (which writes them into models.json and RESULTS.md).

The tool score is the tool-call test's "Right share" for arm A (Voice as it ships): right turns over all turns
that were not misheard and got an answer from the model server, exactly as toolcalls/analyze.py prints it in
toolcalls/RESULTS.md. It is read from that script's own per-turn labels, toolcalls/raw/labels.jsonl, so the
labelling has one home. Local models are scored in Voice's own turn (harness voice-check); the Claude rows in
Claude Code's turn (harness claude-code), with the same requests and checks.

The two recommendations are the author's picks (Dec 2, 2026): a model for conversation and a Claude model for work
(running an app's tool). The app only labels them in the picker; nothing sets the model from them.
"""

import json
from collections import Counter
from pathlib import Path

# The test's harnesses that count: Voice as it ships, and Claude Code with the same one tool.
HARNESSES = ("voice-check", "claude-code")
# The test's names for the Claude models -> their rows in models.json. Claude Sonnet has no row.
CLAUDE_ROWS = {"claude-haiku": "claude-haiku-5-5", "claude-opus": "claude-opus-5-5"}
# recommended.json's work_model -> the row.
WORK_NAMES = {"haiku": "claude-haiku-5-5", "opus": "claude-opus-5-5"}
FIELDS = ("model", "arm", "harness", "label")


def tool_counts(labels_path: Path) -> dict:
    """Row id -> (right, scored) over arm A of the tool-call test."""
    by = {}
    for line in labels_path.read_text().splitlines():
        if not line.strip():
            continue
        r = json.loads(line)
        missing = [k for k in FIELDS if k not in r]
        if missing:
            raise SystemExit(f"{labels_path}: a row lacks {missing}")
        if r["arm"] == "A" and r["harness"] in HARNESSES:
            by.setdefault(CLAUDE_ROWS.get(r["model"], r["model"]), Counter())[r["label"]] += 1
    return {m: (c["right"], sum(c.values()) - c["misheard"] - c["server error"]) for m, c in by.items()}


def tool_score(counts: dict, row_id: str):
    """The share right, 0 to 1, or None when the test did not run this row."""
    right, scored = counts.get(row_id, (0, 0))
    return round(right / scored, 3) if scored else None


def work_pick(work_model, counts: dict) -> tuple:
    """The work recommendation's row id, and the route that chose it.

    work_model is recommended.json's value: "haiku" or "opus" is the author's answer and decides. None applies his
    default: the Claude model the tool-call test found right more often, Haiku on a tie (it speaks sooner).
    """
    if work_model is not None:
        if work_model not in WORK_NAMES:
            raise SystemExit(f"recommended.json: work_model {work_model!r} is not haiku, opus or null")
        return WORK_NAMES[work_model], "answer"
    haiku, opus = (tool_score(counts, WORK_NAMES[k]) for k in ("haiku", "opus"))
    if haiku is None or opus is None:
        raise SystemExit("recommended.json has no work_model, and the tool-call test lacks Claude Haiku or Claude Opus rows")
    return (WORK_NAMES["opus"] if opus > haiku else WORK_NAMES["haiku"]), "default"
