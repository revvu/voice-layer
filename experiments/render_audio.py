"""Render the speech-to-text and end-of-speech clips with Paradee, an openly licensed voice (Apache 2.0).

Run from experiments/, once the app's vendored FluidAudio has its command-line tool:
  make -C ../app vendor && swift build -c release --package-path ../app/vendor/FluidAudio --product fluidaudiocli
  uv run python render_audio.py
The clips are committed, so their voice has to allow sharing them: macOS's own voices do not.

Writes audio/*.wav (16 kHz mono 16-bit) and audio/clips.json. Each clip is the spoken text, trimmed of
the voice's own leading and trailing silence, then exactly 1.0 s of silence. `end_s` is the true end of
speech: the length of the trimmed speech before the silence. Sentences are spoken one at a time, 0.4 s apart, and
each is levelled to the same peak. Paused clips split a sentence in two and
insert 0.4 to 0.6 s of silence between the halves (`pause_at_s`, `pause_s`).
Synthetic speech is a floor: a real voice on a real microphone is the real test.
"""

import json
import re
import subprocess
import tempfile
import wave
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
AUDIO = HERE / "audio"
SR = 16000
PEAK = 0.75  # -2.5 dBFS
SENTENCE_GAP_S = 0.4
TTS = HERE.parent / "app/vendor/FluidAudio/.build/release/fluidaudiocli"
# Speaker name in a clip's id, to Paradee's voice: an American woman and an American man.
VOICES = {"heart": "af_heart", "puck": "am_puck"}
HARD = [
    ("h01-names", "Can you remind Priya Ramanathan and Joaquin Oyelaran about Thursday's meeting?"),
    ("h02-numbers", "My flight is UA 2417, leaving at 6:45 on March 23rd from gate B12."),
    ("h03-money", "I spent three hundred and twelve dollars and forty cents on groceries this month."),
    ("h04-places", "Is Reykjavik further north than Tromsø or Arkhangelsk?"),
]
PAUSED = [  # (id, first half, second half, pause seconds)
    ("p01", "I was thinking about going to the park,", "but it might rain later.", 0.4),
    ("p02", "Can you tell me", "how far away the moon is?", 0.5),
    ("p03", "So the thing is,", "I keep waking up tired.", 0.6),
    ("p04", "What's the quickest way to boil an egg", "so the yolk stays soft?", 0.45),
    ("p05", "I want to pick up a new hobby,", "maybe something creative.", 0.55),
    ("p06", "Hmm,", "which is healthier, coffee or tea?", 0.6),
    ("p07", "Tell me a story about", "a cat who learns to fly.", 0.4),
    ("p08", "If I save forty dollars a week,", "how much will I have after a year?", 0.5),
    ("p09", "I'm a bit nervous about", "a job interview tomorrow.", 0.6),
    ("p10", "What does the word", "serendipity mean?", 0.5),
]


def say(text: str, voice: str) -> np.ndarray:
    """`text` spoken one sentence at a time: the voice's own stop between sentences runs past 0.7 s, long enough
    to end a turn, so a clip of several sentences would not be one turn's worth of speech."""
    gap = np.zeros(int(SENTENCE_GAP_S * SR), dtype=np.float32)
    parts = [x for s in re.split(r"(?<=[.?!])\s+", text) for x in (gap, sentence(s, voice))]
    return np.concatenate(parts[1:])


def sentence(text: str, voice: str) -> np.ndarray:
    with tempfile.TemporaryDirectory() as d:
        spoken, wav = Path(d) / "spoken.wav", Path(d) / "a.wav"
        subprocess.run([str(TTS), "tts", text, "--backend", "paradee", "--voice", VOICES[voice], "--output", str(spoken)],
                       check=True, capture_output=True)
        subprocess.run(["afconvert", "-f", "WAVE", "-d", f"LEI16@{SR}", "-c", "1", str(spoken), str(wav)], check=True)
        with wave.open(str(wav)) as w:
            x = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).astype(np.float32) / 32768
    # Paradee speaks about 6 dB under a voice close to the microphone, which the app's -45 dBFS quiet is set for.
    return trim(x * (PEAK / np.abs(x).max()))


def trim(x: np.ndarray, thresh=0.01) -> np.ndarray:
    idx = np.nonzero(np.abs(x) > thresh)[0]
    return x[idx[0]: idx[-1] + 1] if len(idx) else x


def write(name: str, x: np.ndarray) -> str:
    path = AUDIO / f"{name}.wav"
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((np.clip(x, -1, 1) * 32767).astype(np.int16).tobytes())
    return path.name


def main():
    AUDIO.mkdir(exist_ok=True)
    prompts = json.loads((HERE / "prompts.json").read_text())
    lines = [(s["id"], s["text"]) for s in prompts["single"]] + HARD
    silence = np.zeros(SR, dtype=np.float32)
    clips = []
    for voice in VOICES:
        for cid, text in lines:
            speech = say(text, voice)
            name = f"{cid}-{voice}"
            clips.append({"id": name, "file": write(name, np.concatenate([speech, silence])), "text": text,
                          "voice": voice, "kind": "hard" if cid.startswith("h") else "turn",
                          "end_s": round(len(speech) / SR, 3), "duration_s": round((len(speech) + SR) / SR, 3)})
    for cid, a, b, pause in PAUSED:
        voice = "heart"
        xa, xb = say(a, voice), say(b, voice)
        x = np.concatenate([xa, np.zeros(int(pause * SR), dtype=np.float32), xb])
        name = f"{cid}-paused-{voice}"
        clips.append({"id": name, "file": write(name, np.concatenate([x, silence])), "text": f"{a} {b}",
                      "voice": voice, "kind": "paused", "pause_at_s": round(len(xa) / SR, 3), "pause_s": pause,
                      "end_s": round(len(x) / SR, 3), "duration_s": round((len(x) + SR) / SR, 3)})
    (AUDIO / "clips.json").write_text(json.dumps({"sample_rate": SR, "trailing_silence_s": 1.0, "clips": clips}, indent=1) + "\n")
    print(f"{len(clips)} clips")


if __name__ == "__main__":
    main()
