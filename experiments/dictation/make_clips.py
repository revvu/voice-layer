"""Build the dictation experiment's clip set: dictation/audio/*.wav and dictation/clips.json.

Two kinds of clip, every one 16 kHz mono 16-bit WAV:
- read: 60 LibriSpeech test-clean utterances (openslr.org/12, CC BY 4.0), 5 to 20 s long, drawn with
  random.Random(20261202): one from each of its 40 speakers, then a second from 20 of them, less the one in
  LEFT_OUT, which leaves 59. The only human voices in the run. Reference text has no punctuation.
- dictation: the lines in LINES below, written before any transcription, each spoken by four Mac voices with
  `say`, trimmed of the voice's own leading and trailing silence (render_audio.py's method), with no silence
  added back: a dictation is cut where the hotkey is released, which is the case OpenSuperWhisper's edge
  padding exists for.

Each clip carries `line`, the text line it was made from: the bootstrap in analyze.py resamples by line, so a
dictation line's four voices move together. Audio stays out of git (dictation/.gitignore); clips.json is committed.

Run from experiments/: uv run python dictation/make_clips.py
"""

import hashlib
import json
import random
import subprocess
import tarfile
import tempfile
import urllib.request
import wave
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
AUDIO = HERE / "audio"
CACHE = HERE / "cache"
SR = 16000
SEED = 20261202
VOICES = ["Samantha", "Daniel", "Karen", "Moira"]  # en_US, en_GB, en_AU, en_IE
LIBRI_URL = "https://www.openslr.org/resources/12/test-clean.tar.gz"
# openslr.org serves it at about 100 KB/s from the server; its European mirror (ELDA) is far faster.
LIBRI_MIRROR = "https://openslr.elda.org/resources/12/test-clean.tar.gz"
LIBRI_MD5 = "32fa31d27d2e1cad72775fee3f4849a9"  # as openslr.org/12 lists it
N_READ = 60
LEFT_OUT = "8455-210777-0046"

# Dictation lines, punctuated as a careful typist would type them.
LINES = [
    ("d01-msg", "Running about ten minutes late, sorry! Start without me."),
    ("d02-msg", "Can we push the call to Thursday at 3:30?"),
    ("d03-msg", "Thanks for the review. I fixed both comments and pushed again."),
    ("d04-msg", "Do you want Thai or pizza tonight?"),
    ("d05-msg", "Just landed. I'll call you from the taxi."),
    ("d06-msg", "Happy birthday, Mom! Hope you have a wonderful day."),
    ("d07-msg", "The build is green now, so feel free to merge it."),
    ("d08-msg", "Quick question: is the demo still on for Friday morning?"),
    ("d09-email", "Hi Sarah, thanks for sending the contract over. I've read it, and the only change I'd ask for is in section four, where the payment date should be the first of the month."),
    ("d10-email", "I'm writing to follow up on our conversation last week. Could you send me the updated numbers before Monday, so I can share them with the team?"),
    ("d11-email", "Unfortunately, I won't be able to make the offsite. Please send me the notes afterwards, and I'll catch up."),
    ("d12-todo", "To do: buy milk, renew the passport, and book the dentist."),
    ("d13-todo", "Tomorrow I need to finish the report, call the bank, and pick up the dry cleaning."),
    ("d14-todo", "Remind me to water the plants on Sunday."),
    ("d15-note", "Idea for the app: let each window remember its own voice."),
    ("d16-note", "Meeting notes: we agreed to ship the beta next week, and Tom will write the release notes."),
    ("d17-note", "The bug only happens when the network drops during the upload."),
    ("d18-names", "Ask Priya Ramanathan whether Joaquin can join the call."),
    ("d19-names", "Send the invite to Mei Lin, Oluwaseun Adeyemi, and Siobhan O'Connor."),
    ("d20-names", "Dr. Patel moved my appointment to next Tuesday."),
    ("d21-names", "Lunch with Kenji and Anneliese at the Italian place on Elm Street."),
    ("d22-time", "The flight leaves at 6:45 a.m. on March 23rd."),
    ("d23-time", "Let's meet at noon on Friday, the 14th."),
    ("d24-time", "The standup moved from 9:15 to 9:30, starting next Monday."),
    ("d25-money", "Dinner came to $84.50, so you owe me $42.25."),
    ("d26-money", "The quote was $1,200 for the first month and $950 after that."),
    ("d27-money", "Rent goes up by 3% in January."),
    ("d28-number", "My new number is 415-555-0192."),
    ("d29-number", "The order number is 7 4 2 9 1, placed on the 2nd of June."),
    ("d30-number", "We had 12 sign-ups yesterday and 31 today."),
    ("d31-product", "Open a pull request on GitHub and tag me as a reviewer."),
    ("d32-product", "The sign-in page uses Clerk, and the dashboard is built with Next.js."),
    ("d35-product", "Check whether the Clerk webhook fires when an organization is deleted."),
    ("d36-product", "I pushed the Next.js upgrade to GitHub, but the preview build failed."),
    ("d39-long", "So the plan for this week is simple: Monday and Tuesday on the migration, Wednesday on reviews, and the rest of the week on the dictation experiment."),
    ("d40-long", "If the test passes on the server but fails on my laptop, the difference is probably the model version, not the code."),
    ("d41-question", "What time does the pharmacy close on Saturdays?"),
    ("d42-question", "Did you already pay the electricity bill, or should I?"),
    ("d43-short", "Sounds good."),
    ("d44-short", "Yes, let's do it."),
]


def say(text: str, voice: str) -> np.ndarray:
    with tempfile.TemporaryDirectory() as d:
        aiff = Path(d) / "a.aiff"
        subprocess.run(["say", "-v", voice, "-o", str(aiff), text], check=True)
        return read16k(aiff)


def read16k(path: Path) -> np.ndarray:
    with tempfile.TemporaryDirectory() as d:
        wav = Path(d) / "a.wav"
        subprocess.run(["afconvert", "-f", "WAVE", "-d", f"LEI16@{SR}", "-c", "1", str(path), str(wav)], check=True)
        with wave.open(str(wav)) as w:
            return np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).astype(np.float32) / 32768


def trim(x: np.ndarray, thresh=0.01) -> np.ndarray:
    idx = np.nonzero(np.abs(x) > thresh)[0]
    return x[idx[0]: idx[-1] + 1] if len(idx) else x


def write(name: str, x: np.ndarray) -> str:
    with wave.open(str(AUDIO / f"{name}.wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((np.clip(x, -1, 1) * 32767).astype(np.int16).tobytes())
    return f"{name}.wav"


def clip(cid, file, text, voice, kind, line, n):
    # end_s and duration_s keep sttbench's clip format (it reads them for its end-of-speech runs).
    s = round(n / SR, 3)
    return {"id": cid, "file": file, "text": text, "voice": voice, "kind": kind, "line": line, "end_s": s, "duration_s": s}


def librispeech() -> list[dict]:
    CACHE.mkdir(exist_ok=True)
    tgz = CACHE / "test-clean.tar.gz"
    if not tgz.exists():
        urllib.request.urlretrieve(LIBRI_MIRROR, tgz)
    if hashlib.md5(tgz.read_bytes()).hexdigest() != LIBRI_MD5:
        tgz.unlink()
        raise RuntimeError("test-clean.tar.gz does not match openslr's md5")
    root = CACHE / "LibriSpeech" / "test-clean"
    if not root.exists():
        with tarfile.open(tgz) as t:
            t.extractall(CACHE, filter="data")
    # Every utterance of 5 to 20 s, grouped by speaker; durations from the FLAC header's sample count.
    by_speaker: dict[str, list[tuple[str, str, Path]]] = {}
    for trans in sorted(root.glob("*/*/*.trans.txt")):
        for row in trans.read_text().splitlines():
            uid, text = row.split(" ", 1)
            flac = trans.parent / f"{uid}.flac"
            secs = flac_seconds(flac)
            if 5 <= secs <= 20:
                by_speaker.setdefault(uid.split("-")[0], []).append((uid, text, flac))
    rng = random.Random(SEED)
    speakers = sorted(by_speaker)
    rng.shuffle(speakers)
    # test-clean has only 40 speakers, fewer than N_READ: every speaker gives one utterance, then the first
    # N_READ - 40 speakers in the shuffled order give a second, different one.
    picks = []
    for spk in speakers:
        picks.append(rng.choice(by_speaker[spk]))
    for spk in speakers[: N_READ - len(speakers)]:
        picks.append(rng.choice([u for u in by_speaker[spk] if u not in picks]))
    # Its text holds a word the published repository leaves out. Dropped after the draw, so the other picks stand.
    picks = [p for p in picks if p[0] != LEFT_OUT]
    out = []
    for uid, text, flac in picks:
        spk = uid.split("-")[0]
        x = read16k(flac)
        out.append(clip(f"ls-{uid}", write(f"ls-{uid}", x), text, f"librispeech speaker {spk}", "read", f"ls-{uid}", len(x)))
    return out


def flac_seconds(path: Path) -> float:
    b = path.read_bytes()[:42]  # "fLaC" + STREAMINFO block header (4) + STREAMINFO (34)
    info = int.from_bytes(b[18:26], "big")
    rate = info >> 44
    total = info & ((1 << 36) - 1)
    return total / rate


def main():
    AUDIO.mkdir(exist_ok=True)
    clips = []
    try:
        clips += librispeech()
    except Exception as e:  # the task's fallback: more dictation lines instead, said in RESULTS.md
        raise SystemExit(f"LibriSpeech failed: {e}")
    for line, text in LINES:
        for voice in VOICES:
            x = trim(say(text, voice))
            cid = f"{line}-{voice.lower()}"
            clips.append(clip(cid, write(cid, x), text, voice, "dictation", line, len(x)))
    meta = {"sample_rate": SR, "seed": SEED, "voices": VOICES, "librispeech": LIBRI_URL,
            "read_lines": sum(c["kind"] == "read" for c in clips), "dictation_lines": len(LINES), "clips": clips}
    (HERE / "clips.json").write_text(json.dumps(meta, indent=1, ensure_ascii=False) + "\n")
    print(f"{len(clips)} clips")


if __name__ == "__main__":
    main()
