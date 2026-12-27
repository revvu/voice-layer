"""Freezes wake.py on hand-made cases: a name first, a name mid-sentence, "none" with a high first answer and with a
low one, and the scoring over the clip groups."""

from wake import b1, name_anywhere, name_first, score

NAMES = ["Brindle", "Clock"]


def test_name_first():
    assert name_first("Brindle, plan my day.", NAMES) == "brindle"
    assert name_first("CLOCK, set an alarm", NAMES) == "clock"


def test_name_mid_sentence():
    assert name_first("plan my day in Brindle", NAMES) is None
    assert name_anywhere("plan my day in Brindle", NAMES) == "brindle"
    assert name_anywhere("the clock in Brindle", NAMES) == "clock"  # the first name written wins
    assert name_anywhere("brindled away", NAMES) is None  # whole words only


def test_none_with_high_first_answer_goes_to_active():
    assert b1(0.9, "none", "brindle") == "brindle"
    assert b1(0.5, None, "clock") == "clock"  # at the threshold counts
    assert b1(0.9, "com.example.clock", "brindle") == "clock"  # Jev's named app wins over the active one


def test_none_with_low_first_answer_is_no_wake():
    assert b1(0.3, "none", "brindle") is None
    assert b1(0.3, "com.example.clock", "brindle") is None
    assert b1(None, None, "brindle") is None  # no call: the detector never made a segment


def test_score():
    s = score({"q01": "brindle", "n02": "brindle", "q03": None, "q02": "clock", "x03": "brindle", "z01": None})
    assert s["named"] == ["q01", "n02"]
    assert s["right"] == ["q01"]
    assert s["wrong"] == ["n02"]  # n02 names Clock
    assert s["missed_named"] == ["q03", "n01", "p01", "b01"]
    assert s["unnamed"] == ["q02"]  # any open app is right on an unnamed clip
    assert (s["fnv"], s["fns"]) == (["x03"], [])
    assert score({"q01": ""})["wrong"] == []  # a wake whose app is not known is not a wrong app
