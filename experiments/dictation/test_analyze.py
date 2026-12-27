"""Freezes the dictation analysis: the two normalisers on fixed strings and the pass rule on fixed ranges.

Run from experiments/: uv run --with pytest pytest dictation/test_analyze.py
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from analyze import bootstrap, errors, norm, percentile, punct_tokens, verdict  # noqa: E402


def test_norm_matches_the_earlier_comparison():
    assert norm("Hello, World!  It’s 3:30.") == "hello world it's 3 30"
    assert norm("  Next.js and GitHub  ") == "next js and github"


def test_punct_tokens_keeps_case_and_splits_punctuation():
    assert punct_tokens("Hi Sarah, it's $84.50!").split() == ["Hi", "Sarah", ",", "it's", "$", "84", ".", "50", "!"]
    assert punct_tokens("Next.js").split() == ["Next", ".", "js"]


def test_w_ignores_case_and_punctuation_p_does_not():
    assert errors("Sounds good.", "sounds good", "W") == (0, 2)
    # P: "Sounds good ." against "sounds good": one substitution (case) and one deletion (the full stop).
    assert errors("Sounds good.", "sounds good", "P") == (2, 3)
    assert errors("Yes, let's do it.", "Yes, let's do it.", "P") == (0, 6)


def test_empty_hypothesis_counts_every_word():
    assert errors("Sounds good.", "", "W") == (2, 2)
    assert errors("Sounds good.", "", "P") == (3, 3)


def test_percentile_interpolates():
    assert percentile([0, 10], 50) == 5
    assert percentile([1, 2, 3, 4, 5], 0) == 1
    assert percentile([1, 2, 3, 4, 5], 100) == 5


def test_bootstrap_is_paired_and_deterministic():
    per_line = {f"l{i}": {"osw": (i % 3, 10), "a": (i % 3, 10), "b": (i % 3 + 1, 10)} for i in range(20)}
    assert bootstrap(per_line, "a") == (0.0, 0.0, 0.0)  # identical sides: no difference in any resample
    d, lo, hi = bootstrap(per_line, "b")
    assert (d, lo, hi) == (10.0, 10.0, 10.0)  # one more error per 10-word line, always
    assert bootstrap(per_line, "b") == (d, lo, hi)


def cand(name, W, lo_W, hi_W, lo_P, hi_P, lat=0.1):
    return {"name": name, "W": W, "lo_W": lo_W, "hi_W": hi_W, "lo_P": lo_P, "hi_P": hi_P, "median_latency": lat}


def test_range_touching_the_line_from_below_passes():
    assert verdict([cand("a", 8, -0.5, 1.0, -0.2, 1.0)]) == ("build", "a")


def test_range_touching_the_line_from_above_is_too_close_not_fail():
    # lo exactly 1.0 is not wholly above the line, so it does not fail; hi above 1.0 does not pass.
    assert verdict([cand("a", 8, 1.0, 2.0, 0.0, 0.5)]) == ("too close", None)
    assert verdict([cand("a", 8, 0.0, 0.5, 1.0, 2.0)]) == ("too close", None)


def test_wholly_above_on_one_score_fails():
    assert verdict([cand("a", 8, 1.01, 2.0, -1, 0), cand("b", 7, -1, 0, 1.5, 3)]) == ("don't build", None)


def test_lowest_w_candidate_fails_p_while_another_passes():
    best_w = cand("a", 7.0, -1.0, 0.5, 1.2, 2.5)  # lowest W, but its P range sits wholly above the line
    other = cand("b", 7.5, -0.5, 0.8, -0.3, 0.9)
    assert verdict([best_w, other]) == ("build", "b")


def test_pick_is_lowest_w_then_lower_latency():
    a = cand("a", 7.0, -1, 0.5, -1, 0.5, lat=0.3)
    b = cand("b", 7.0, -1, 0.5, -1, 0.5, lat=0.1)
    c = cand("c", 6.0, -1, 0.5, -1, 0.5, lat=0.9)
    assert verdict([a, b]) == ("build", "b")
    assert verdict([a, b, c]) == ("build", "c")


def test_mixed_is_too_close():
    assert verdict([cand("a", 8, 0.2, 1.8, -1, 0.5), cand("b", 9, 1.5, 3, -1, 0.5)]) == ("too close", None)
