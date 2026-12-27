"""The wake scorer: where each clip's turn went, by the app's wake rules, scored over the bench's clip groups.

What it is for: one definition of a right wake, a wrong app and a false wake, applied the same way to the Dec 4 rows
(the shipped name check, Jev, the keyword spotter) and to the wake fixes (B1, the recognisers given the names, the
combined row), so their rows compare like with like.
Why no library scores it: it is the app's own wake rule over these clip groups. A turn goes to Voice when it is said
to Voice, to the app it names, else to the active app (AppName.swift's match and resolve, JevClient.chosenApp, and
The author's rule that the latest of naming or focusing wins); no wake-word or intent benchmark scores that.
Frozen by test_wake.py on hand-made cases.

A decision is None (no wake) or the app the turn went to, as a lower-case name ("brindle"); "" is a wake whose app is
not known (the shipped "not open" line).
"""

from __future__ import annotations

import re

import common

THRESHOLD = 0.5  # JevClient's threshold: Jev's "said to Voice?" answer at or above it is a turn for Voice


def words(text: str | None) -> list[str]:
    """Lower-cased words, as AppName.words folds them (case and accents; NLTokenizer splits on the same boundaries
    for these names)."""
    import unicodedata
    folded = unicodedata.normalize("NFKD", (text or "").lower())
    folded = "".join(c for c in folded if not unicodedata.combining(c))
    return re.findall(r"[a-z0-9']+", folded)


def name_first(text: str | None, names: list[str]) -> str | None:
    """AppName.match: the name whose words open the transcript (the longest wins); None when no name opens it."""
    said = words(text)
    best = None
    for n in names:
        w = words(n)
        if w and said[:len(w)] == w and (best is None or len(w) > len(words(best))):
            best = n
    return best and best.lower()


def name_anywhere(text: str | None, names: list[str]) -> str | None:
    """The first name written anywhere in the transcript, as whole words."""
    said = words(text)
    hits = []
    for n in names:
        w = words(n)
        for i in range(len(said) - len(w) + 1):
            if w and said[i:i + len(w)] == w:
                hits.append((i, n.lower()))
                break
    return min(hits)[1] if hits else None


def app_name(app_id: str | None) -> str | None:
    """Jev's chosen app is a bundle identifier (com.example.clock); "none" or nothing is no app."""
    if not app_id or app_id == "none":
        return None
    return app_id.rsplit(".", 1)[-1].lower()


def b1(addressed: float | None, app_id: str | None, active: str) -> str | None:
    """Fix B1: the turn goes to Voice when Jev's first answer is at or above the threshold; to the app Jev names, else
    to the active app."""
    if addressed is None or addressed < THRESHOLD:
        return None
    return app_name(app_id) or active


def score(decisions: dict[str, str | None]) -> dict:
    """Per mic: the clips each group woke on, and on named clips the right and wrong apps.
    Unnamed for-Voice clips name no app, so any open app counts as right there."""
    woke = lambda c: decisions.get(c) is not None
    named = [c for c in common.NAMED if woke(c)]
    right = [c for c in named if decisions[c] == common.NAMED_APP[c]]
    wrong = [c for c in named if decisions[c] and decisions[c] != common.NAMED_APP[c]]
    return {"named": named, "right": right, "wrong": wrong,
            "missed_named": [c for c in common.NAMED if not woke(c)],
            "unnamed": [c for c in common.UNNAMED if woke(c)],
            "fnv": [c for c in common.NOT_FOR_VOICE if woke(c)],
            "fns": [c for c in common.NO_SPEECH if woke(c)]}
