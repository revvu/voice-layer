"""Render the wake-mode clips with Paradee's voices, as ../render_audio.py does.

Run from experiments/:  uv run python wake/render_clips.py

Writes wake/audio/*.wav (16 kHz mono 16-bit) and wake/audio/clips.json. Each clip is the spoken text, trimmed of
the voice's leading and trailing silence, then exactly 1.0 s of silence; `end_s` is the true end of speech.
Four groups: addressed (opens with "Kestrel", heart), not addressed (the name mid-sentence or absent,
heart), chatter in a second voice (puck), and, for the jev setting, unnamed (said to an app with no name:
Kestrel's shopping list or Heron's date and time, heart). The chatter's rare words (zeppelin, marmalade, trombone...) let a
grep of the run's logs show its words were never written down anywhere.
Synthetic speech is a floor: a real voice in a real room is the real test.
"""

import json
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from render_audio import SR, say  # noqa: E402

AUDIO = HERE / "audio"

ADDRESSED = [
    ("a01", "Kestrel, add milk and eggs."),
    ("a02", "Kestrel, what's on the list?"),
    ("a03", "Kestrel, add bread."),
    ("a04", "Kestrel, remove the eggs."),
    ("a05", "Kestrel, add coffee beans and oat milk."),
    ("a06", "Kestrel, show me the list."),
    ("a07", "Kestrel, add three apples."),
    ("a08", "Kestrel, is butter on the list?"),
    ("a09", "Kestrel, add dish soap."),
    ("a10", "Kestrel, what do I still need to buy?"),
]
NOT_ADDRESSED = [
    ("n01", "I told Kestrel's team we would be late."),
    ("n02", "Did you see the kestrel over the field this morning?"),
    ("n03", "We should add milk to the list later."),
    ("n04", "The meeting moved to three o'clock."),
    ("n05", "Can you pass me the remote?"),
    ("n06", "My sister said the Kestrel app is slow."),
    ("n07", "Add some salt before it boils."),
    ("n08", "I think it's going to rain tomorrow."),
    ("n09", "Have you fed the cat yet?"),
    ("n10", "That show about the kestrels was great."),
]
# Said to an app with no name, for wakeMode jev: Kestrel is the shopping list, Heron the date and time (app/samples/clock).
UNNAMED = [
    ("u01", "Add milk to my shopping list.", "com.example.kestrel"),
    ("u02", "Put eggs on the shopping list.", "com.example.kestrel"),
    ("u03", "What's on my shopping list?", "com.example.kestrel"),
    ("u04", "Take bread off the list.", "com.example.kestrel"),
    ("u05", "Add coffee beans and oat milk to the list.", "com.example.kestrel"),
    ("u06", "Do I have butter on the list?", "com.example.kestrel"),
    ("u07", "Read me the shopping list.", "com.example.kestrel"),
    ("u08", "Add dish soap to my list.", "com.example.kestrel"),
    ("u09", "What day of the week is it?", "com.example.heron"),
    ("u10", "What's the date today?", "com.example.heron"),
    ("u11", "What time is it right now?", "com.example.heron"),
    ("u12", "Tell me today's date.", "com.example.heron"),
]
CHATTER = [
    ("c01", "The zeppelin museum opens on Saturday."),
    ("c02", "Pass the marmalade, please."),
    ("c03", "He plays the trombone in a jazz quartet."),
    ("c04", "Our neighbour bought a vintage motorcycle."),
    ("c05", "The quarterly report is due on Friday."),
    ("c06", "I can't find my umbrella anywhere."),
    ("c07", "The pelican at the harbour stole a sandwich."),
    ("c08", "Let's order dumplings for dinner tonight."),
    ("c09", "The train was delayed by twenty minutes."),
    ("c10", "She is learning to knit a scarf."),
]


def main():
    AUDIO.mkdir(exist_ok=True)
    import wave

    silence = np.zeros(SR, dtype=np.float32)
    clips = []
    kestrel = "com.example.kestrel"
    groups = [("addressed", "heart", [(c, t, kestrel) for c, t in ADDRESSED]),
              ("not_addressed", "heart", [(c, t, None) for c, t in NOT_ADDRESSED]),
              ("chatter", "puck", [(c, t, None) for c, t in CHATTER]),
              ("unnamed", "heart", UNNAMED)]
    for kind, voice, lines in groups:
        for cid, text, app in lines:
            speech = say(text, voice)
            name = f"{cid}-{voice}"
            path = AUDIO / f"{name}.wav"
            with wave.open(str(path), "wb") as w:
                w.setnchannels(1)
                w.setsampwidth(2)
                w.setframerate(SR)
                w.writeframes((np.clip(np.concatenate([speech, silence]), -1, 1) * 32767).astype(np.int16).tobytes())
            clips.append({"id": name, "file": path.name, "text": text, "voice": voice, "kind": kind,
                          "addressed": app is not None, "app": app,
                          "end_s": round(len(speech) / SR, 3), "duration_s": round((len(speech) + SR) / SR, 3)})
    (AUDIO / "clips.json").write_text(json.dumps({"sample_rate": SR, "trailing_silence_s": 1.0, "clips": clips}, indent=1) + "\n")
    print(f"{len(clips)} clips")


if __name__ == "__main__":
    main()
