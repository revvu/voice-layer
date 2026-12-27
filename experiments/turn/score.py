"""Scores turn segments against the labels: is anyone speaking, and have they finished.

What it is for: one definition of found, false turn, start lag, end delay, never ended and early cut, applied the
same way to every option on the bench (detectors through the shared end rule, and voice-check's own output).
Why no library covers it: VAD benchmarks (pyannote.metrics, the Silero and TEN quality tables) score frame-level
speech/non-speech, not turns, and none scores a turn's end against a labelled end with pauses inside, which is what
decides when Voice answers. Frozen by test_score.py on hand-made label and segment pairs.

A segment is (start, end_voice, end): where its voice began, where the silence that ended it began, and when the
turn ended (None for the last two if it never ended within the clip and its room-sound tail).
"""

from __future__ import annotations

from dataclasses import dataclass, field
from statistics import median

EARLY_MARGIN = 0.05  # an end decided more than this before the true end cuts him off (voice-check's own margin)


@dataclass
class Seg:
    start: float
    end_voice: float | None
    end: float | None

    @property
    def voice_until(self) -> float:
        return float("inf") if self.end_voice is None else self.end_voice


@dataclass
class ClipScore:
    found: bool | None = None  # None: no labelled speech to find
    start_lag: float | None = None
    end_delay: float | None = None
    never_ended: bool = False
    early_cuts: int = 0
    false_turns: int = 0


def score_clip(label: dict, segs: list[Seg]) -> ClipScore:
    ts, te = label.get("start"), label.get("end")
    out = ClipScore()
    if ts is None:  # no speech of his: every turn is a false one
        out.false_turns = len(segs)
        return out
    hits = [s for s in segs if s.start < te and s.voice_until > ts]
    out.false_turns = len(segs) - len(hits)
    out.found = bool(hits)
    if not hits:
        return out
    out.start_lag = round(hits[0].start - ts, 3)
    out.early_cuts = sum(1 for s in hits if s.end is not None and s.end < te - EARLY_MARGIN)
    last = hits[-1]
    if last.end is None:
        out.never_ended = True
    else:
        out.end_delay = round(last.end - te, 3)
    return out


@dataclass
class Summary:
    speech_clips: int = 0
    found: int = 0
    missed: list[str] = field(default_factory=list)
    false_turns: int = 0
    false_on: list[str] = field(default_factory=list)
    start_lag_median: float | None = None
    end_delay_median: float | None = None
    end_delay_max: float | None = None
    never_ended: list[str] = field(default_factory=list)
    early_cuts: int = 0
    early_on: list[str] = field(default_factory=list)


def summarise(scores: dict[str, ClipScore]) -> Summary:
    s = Summary()
    lags, delays = [], []
    for cid, c in scores.items():
        if c.false_turns:
            s.false_turns += c.false_turns
            s.false_on.append(cid)
        if c.found is None:
            continue
        s.speech_clips += 1
        if not c.found:
            s.missed.append(cid)
            continue
        s.found += 1
        lags.append(c.start_lag)
        if c.never_ended:
            s.never_ended.append(cid)
        else:
            delays.append(c.end_delay)
        if c.early_cuts:
            s.early_cuts += c.early_cuts
            s.early_on.append(cid)
    s.start_lag_median = round(median(lags), 3) if lags else None
    s.end_delay_median = round(median(delays), 3) if delays else None
    s.end_delay_max = round(max(delays), 3) if delays else None
    return s


def held_open(segs: list[Seg], length: float) -> float:
    """Background media alone: the longest time a turn stayed open (to the clip's end if it never ended)."""
    return round(max(((s.end if s.end is not None else length) - s.start for s in segs), default=0.0), 3)
