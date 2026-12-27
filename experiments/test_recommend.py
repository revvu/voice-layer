"""The tool score and the two recommendations in models.json, against the tool-call test's own results.

Run from experiments/:  uv run python -m unittest test_recommend
"""

import json
import re
import tempfile
import unittest
from pathlib import Path

import recommend

HERE = Path(__file__).resolve().parent
LABELS = HERE / "toolcalls" / "raw" / "labels.jsonl"


def printed_right_shares():
    """Row id -> (right, scored), read from the arm A table toolcalls/RESULTS.md prints."""
    names = json.loads((HERE / "toolcalls" / "names.json").read_text())
    ids = {name: recommend.CLAUDE_ROWS.get(model, model) for model, name in names.items()}
    table = (HERE / "toolcalls" / "RESULTS.md").read_text().split("## Arm A: Voice as it ships")[1].split("\n## ")[0]
    header = next(l for l in table.splitlines() if l.startswith("| Model |"))
    col = [c.strip() for c in header.strip("|").split("|")].index("Right share")
    out = {}
    for line in table.splitlines():
        cells = [c.strip() for c in line.strip("|").split("|")]
        if len(cells) > col and cells[1] in recommend.HARNESSES:
            right, scored = map(int, re.match(r"(\d+)/(\d+)", cells[col]).groups())
            out[ids[cells[0]]] = (right, scored)
    return out


def labels_file(counts):
    """A labels.jsonl holding, per Claude model, that many right and wrong arm A turns."""
    f = tempfile.NamedTemporaryFile("w", suffix=".jsonl", delete=False)
    for model, (right, wrong) in counts.items():
        for label, n in (("right", right), ("wrong", wrong)):
            for _ in range(n):
                f.write(json.dumps({"model": model, "arm": "A", "harness": "claude-code", "label": label}) + "\n")
    f.close()
    return Path(f.name)


class ToolScore(unittest.TestCase):
    def setUp(self):
        self.file = json.loads((HERE / "models.json").read_text())
        self.rows = {m["id"]: m for m in self.file["models"]}

    def test_every_row_carries_the_right_share_the_tool_call_test_prints(self):
        printed = printed_right_shares()
        self.assertIn("claude-opus-5-5", printed)
        self.assertIn("mlx-community/gemma-4-e2b-it-4bit", printed)
        for row_id, row in self.rows.items():
            self.assertIn("tool_score", row, row_id)
            if row_id in printed:
                right, scored = printed[row_id]
                self.assertEqual(row["tool_score"], round(right / scored, 3), row_id)
            else:
                self.assertIsNone(row["tool_score"], row_id)

    def test_the_counts_come_from_the_real_labels(self):
        counts = recommend.tool_counts(LABELS)
        printed = printed_right_shares()
        self.assertEqual({k: v for k, v in counts.items() if k in self.rows},
                         {k: v for k, v in printed.items() if k in self.rows})
        # Claude Sonnet and Apple's own-turn program have no picker row.
        self.assertNotIn("claude-sonnet", self.rows)
        self.assertNotIn("apple-foundation-own-turn", counts)

    def test_turns_that_were_misheard_or_got_no_answer_are_not_scored(self):
        f = labels_file({"claude-opus": (3, 1)})
        with f.open("a") as out:
            for label in ("misheard", "server error"):
                out.write(json.dumps({"model": "claude-opus", "arm": "A", "harness": "claude-code", "label": label}) + "\n")
            out.write(json.dumps({"model": "claude-opus", "arm": "B", "harness": "claude-code", "label": "wrong"}) + "\n")
        self.assertEqual(recommend.tool_counts(f), {"claude-opus-5-5": (3, 4)})

    def test_a_label_row_missing_a_field_stops_the_run(self):
        f = Path(tempfile.mkstemp(suffix=".jsonl")[1])
        f.write_text(json.dumps({"model": "claude-opus", "arm": "A", "label": "right"}) + "\n")
        with self.assertRaises(SystemExit):
            recommend.tool_counts(f)


class Recommended(unittest.TestCase):
    def test_conversation_is_the_default_pick_and_work_is_a_claude_row(self):
        file = json.loads((HERE / "models.json").read_text())
        rows = {m["id"]: m for m in file["models"]}
        self.assertEqual(file["recommended"]["conversation"], file["default_model"])
        self.assertEqual(file["default_model"], "mlx-community/gemma-4-e2b-it-4bit")
        picked = json.loads((HERE / "recommended.json").read_text())
        self.assertEqual(file["recommended"]["work"], recommend.work_pick(picked["work_model"], recommend.tool_counts(LABELS))[0])
        self.assertEqual(rows[file["recommended"]["work"]]["runtime"], "claude-code")

    def test_his_answer_names_the_row(self):
        self.assertEqual(recommend.work_pick("haiku", {}), ("claude-haiku-5-5", "answer"))
        self.assertEqual(recommend.work_pick("opus", {}), ("claude-opus-5-5", "answer"))
        with self.assertRaises(SystemExit):
            recommend.work_pick("sonnet", {})

    def test_with_no_answer_the_one_right_more_often_wins_and_haiku_takes_a_tie(self):
        def pick(haiku, opus):
            return recommend.work_pick(None, recommend.tool_counts(labels_file({"claude-haiku": haiku, "claude-opus": opus})))

        self.assertEqual(pick((21, 9), (28, 2)), ("claude-opus-5-5", "default"))
        self.assertEqual(pick((28, 2), (21, 9)), ("claude-haiku-5-5", "default"))
        self.assertEqual(pick((25, 5), (25, 5)), ("claude-haiku-5-5", "default"))
        # A tie in share, not in counts.
        self.assertEqual(pick((10, 5), (20, 10)), ("claude-haiku-5-5", "default"))

    def test_with_no_answer_and_one_claude_unmeasured_the_run_stops(self):
        with self.assertRaises(SystemExit):
            recommend.work_pick(None, recommend.tool_counts(labels_file({"claude-opus": (28, 2)})))


if __name__ == "__main__":
    unittest.main()
