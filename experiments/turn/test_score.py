"""Freezes score.py on hand-made label and segment pairs: one hit, one miss, one early cut, one never ended."""

from score import Seg, held_open, score_clip, summarise

LABEL = {"start": 1.0, "end": 3.0, "pauses": [[1.8, 2.4]]}


def test_hit():
    c = score_clip(LABEL, [Seg(1.1, 3.0, 3.7)])
    assert (c.found, c.start_lag, c.end_delay, c.never_ended, c.early_cuts, c.false_turns) == (True, 0.1, 0.7, False, 0, 0)


def test_miss():
    c = score_clip(LABEL, [Seg(4.0, 4.5, 5.2)])  # a turn wholly after his speech: a miss and a false turn
    assert (c.found, c.false_turns, c.end_delay) == (False, 1, None)


def test_early_cut():
    c = score_clip(LABEL, [Seg(1.0, 1.8, 2.5), Seg(2.4, 3.0, 3.7)])  # ended in the pause, then a second turn
    assert (c.found, c.early_cuts, c.end_delay, c.false_turns) == (True, 1, 0.7, 0)


def test_never_ended():
    c = score_clip(LABEL, [Seg(1.0, None, None)])
    assert (c.found, c.never_ended, c.end_delay) == (True, True, None)


def test_no_speech_clip():
    c = score_clip({"start": None, "end": None, "pauses": []}, [Seg(2.0, None, None)])
    assert (c.found, c.false_turns) == (None, 1)
    assert held_open([Seg(2.0, None, None)], 30.0) == 28.0


def test_summary():
    s = summarise({"a": score_clip(LABEL, [Seg(1.1, 3.0, 3.7)]), "b": score_clip(LABEL, []),
                   "c": score_clip(LABEL, [Seg(1.0, None, None)]), "z": score_clip({"start": None, "end": None}, [])})
    assert (s.speech_clips, s.found, s.missed, s.never_ended, s.end_delay_median, s.false_turns) == (3, 2, ["b"], ["c"], 0.7, 0)
