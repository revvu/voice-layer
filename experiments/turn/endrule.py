"""The app's end rule, copied to Python so every detector on the bench is judged by the same timer.

What it is for: the table must compare hearing (is this frame voice?), not timers, so each detector's per-frame
voice or not-voice is fed through one copy of the rule the app ships, TurnTimer in
app/Sources/VoiceCore/EndOfSpeech.swift (0.3 s of voice starts a turn, a 0.15 s gap before then forgets it, 0.7 s of
no voice ends it), and LevelDetector beside it (32 ms frames, voice when louder than -45 dBFS).
Why no library covers it: it is the app's own rule; VAD libraries ship their own, different hysteresis.
Frozen by test_endrule.py: on the padded laptop clips its segments match voice-check's within one 32 ms frame.
"""

from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np

PAUSE = 0.7  # EndOfSpeech.defaultPause
MIN_SPEECH = 0.3  # EndOfSpeech.minSpeech
START_GAP = 0.15  # TurnTimer's startGap
FLOOR_DB = -45.0  # EndOfSpeech.defaultFloorDB
EPS = 1e-9


@dataclass
class Event:
    kind: str  # "started" or "ended"
    at: float  # started: where the voice began; ended: where the silence began
    decided: float  # the end of the frame that settled it


@dataclass
class TurnTimer:
    pause: float = PAUSE
    min_speech: float = MIN_SPEECH
    start_gap: float = START_GAP
    in_speech: bool = False
    _run_start: float | None = None
    _voiced: float = 0.0
    _last_voiced: float = 0.0
    _silence_start: float | None = None

    def frame(self, voice: bool, start: float, end: float) -> Event | None:
        if not self.in_speech:
            if voice:
                if self._run_start is None:
                    self._run_start, self._voiced = start, 0.0
                self._voiced += end - start
                self._last_voiced = end
                if self._voiced >= self.min_speech - EPS:
                    s = self._run_start
                    self.in_speech, self._run_start, self._silence_start = True, None, None
                    return Event("started", s, end)
            elif self._run_start is not None and end - self._last_voiced >= self.start_gap - EPS:
                self._run_start = None
            return None
        if voice:
            self._silence_start = None
            return None
        if self._silence_start is None:
            self._silence_start = start
        if end - self._silence_start >= self.pause - EPS:
            s = self._silence_start
            self.in_speech, self._silence_start = False, None
            return Event("ended", s, end)
        return None


@dataclass
class Segment:
    start: float  # where the voice began (Event.at)
    start_decided: float
    end: float | None = None  # when the turn ended (Event.decided), None if it never ended
    end_silence: float | None = None  # where the silence that ended it began (Event.at)
    extra: dict = field(default_factory=dict)


def segments(frames, timer: TurnTimer | None = None) -> list[Segment]:
    """frames: (voice, start, end) in order. Returns each turn the rule starts, with its end if it ended."""
    timer = timer or TurnTimer()
    out: list[Segment] = []
    for voice, s, e in frames:
        ev = timer.frame(bool(voice), s, e)
        if ev and ev.kind == "started":
            out.append(Segment(ev.at, ev.decided))
        elif ev and ev.kind == "ended":
            out[-1].end, out[-1].end_silence = ev.decided, ev.at
    return out


def frame_dbfs(x: np.ndarray, n: int) -> np.ndarray:
    k = len(x) // n
    f = x[: k * n].reshape(k, n).astype(np.float64)
    return 20 * np.log10(np.maximum(np.sqrt((f ** 2).mean(axis=1)), 1e-7))


def level_frames(x16: np.ndarray, floor_db: float = FLOOR_DB, offset: int = 0):
    """LevelDetector's frames: 512 samples (32 ms at 16 kHz), voice when louder than the floor.
    offset: samples of the detector's frame grid before the clip's first sample (voice-check's clips land mid-grid)."""
    n, sr = 512, 16000.0
    x = np.concatenate([np.zeros(offset, np.float32), x16]) if offset else x16
    db = frame_dbfs(x, n)
    for i, d in enumerate(db):
        yield d > floor_db, (i * n - offset) / sr, ((i + 1) * n - offset) / sr
