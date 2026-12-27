"""Freezes endrule.py: the app's rule on hand-made frames, and parity with voice-check on his padded laptop clips.

Parity: with the shipped loudness line as detector, the Python rule's first segment start and end on each padded
laptop clip match voice-check's (raw/shipped-converse.jsonl) within one 32 ms frame. The frame grid is placed where
voice-check's pump put the clip (at mod 512 samples). Needs the padded clips (common.py), so it skips without them.
"""

import json

import numpy as np
import pytest

import common
import endrule

FRAME = 0.032


def frames(pattern: str, dt: float = FRAME):
    return [(c == "#", i * dt, (i + 1) * dt) for i, c in enumerate(pattern)]


def test_starts_after_min_speech_and_ends_after_pause():
    segs = endrule.segments(frames("." * 5 + "#" * 20 + "." * 30))
    assert len(segs) == 1
    assert segs[0].start == pytest.approx(5 * FRAME)
    assert segs[0].start_decided == pytest.approx(15 * FRAME)  # 10 frames = 0.32 s >= 0.3 s
    assert segs[0].end_silence == pytest.approx(25 * FRAME)
    assert segs[0].end == pytest.approx(47 * FRAME)  # 22 frames = 0.704 s >= 0.7 s


def test_short_blip_is_forgotten():
    assert endrule.segments(frames("###" + "." * 10 + "###" + "." * 10)) == []


def test_pause_shorter_than_rule_keeps_turn_open():
    segs = endrule.segments(frames("#" * 20 + "." * 20 + "#" * 10 + "." * 25))
    assert len(segs) == 1 and segs[0].end_silence == pytest.approx(50 * FRAME)


def test_never_ended():
    segs = endrule.segments(frames("#" * 40))
    assert len(segs) == 1 and segs[0].end is None


def parity_rows():
    path = common.HERE / "raw" / "shipped-converse.jsonl"
    if not path.exists():
        return []
    return [d for d in map(json.loads, path.read_text().splitlines()) if d["mic"] == "laptop"]


@pytest.mark.skipif(not common.PADDED.exists(), reason="padded clips not made (run common.py)")
@pytest.mark.parametrize("row", parity_rows(), ids=lambda r: r["id"])
def test_parity_with_voice_check(row):
    path = common.loop_path("laptop") if row["id"] == "b03-loop30" else common.padded_path("laptop", row["id"])
    x, sr = common.read(path)
    x16 = common.at16k(x, sr)
    offset = int(round(row["at_s"] * 16000)) % 512
    segs = endrule.segments(endrule.level_frames(x16, offset=offset))
    first = segs[0] if segs else None
    if row["detected_start"] is None:
        assert first is None
        return
    assert first is not None
    assert abs(first.start - row["detected_start"]) <= FRAME + 1e-6
    ended = [s for s in segs if s.end is not None]
    clip_end = len(x16) / 16000
    if row["detected_end"] is None or row["detected_end"] > clip_end:  # voice-check's digital silence ended it
        assert not ended or ended[0].end > clip_end - FRAME
    else:
        assert ended and abs(ended[0].end - row["detected_end"]) <= FRAME + 1e-6


def test_parity_rows_present():
    assert len(parity_rows()) >= 20, "raw/shipped-converse.jsonl must hold the laptop run (shipped.sh, shipped.py)"
    # where the clip starts on voice-check's clock, recovered from its true start and, independently, its true end
    assert np.all([abs(r["at_s"] - r["at_check_s"]) <= 0.011 for r in parity_rows()])
