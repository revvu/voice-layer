"""Measure `voice listen --live` on speech made by macOS's `say`: word error, single-letter accuracy, how long after a
word ends its confirmed line arrives, and when the end-of-speech line fires.

It runs the real path an app uses: `voice-check --serve` serves Voice's attach socket with each take playing the next
clip into the frame sink at speaking speed, as the microphone would (never the microphone itself: its permission
prompt hangs a Mac with nobody at it), and `voice listen --app Measure --live` sends start, then stop once the clip
has played. Build both first, from app/:

    swift build -c release --product voice-check && swift build -c release --product voice-cli
    python3 -I ../experiments/live/measure.py [--no-boost] [--work DIR] [--out results.json]

With boosting on (the default) the listen passes words.txt, 3D Scratch's letters and command words, as --boost.
"""

import argparse
import json
import math
import os
import queue
import re
import statistics
import struct
import subprocess
import sys
import tempfile
import threading
import time
import wave
from pathlib import Path

HERE = Path(__file__).resolve().parent
APP = HERE.parent.parent / "app"
VOICE_CHECK = APP / ".build" / "release" / "voice-check"
VOICE = APP / ".build" / "release" / "voice-cli"
NUMBERS = {"zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6",
           "seven": "7", "eight": "8", "nine": "9", "ten": "10"}
LETTERS = {chr(c) for c in range(ord("a"), ord("z") + 1)}


def normalize(text):
    words = re.sub(r"[^a-z0-9' ]", " ", text.lower().replace("-", " ")).split()
    return [NUMBERS.get(w, w) for w in words]


def align(ref, hyp):
    """Levenshtein alignment: (errors, [(ref word or None, hyp word or None)])."""
    n, m = len(ref), len(hyp)
    d = [[0] * (m + 1) for _ in range(n + 1)]
    for i in range(n + 1):
        d[i][0] = i
    for j in range(m + 1):
        d[0][j] = j
    for i in range(1, n + 1):
        for j in range(1, m + 1):
            d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (ref[i - 1] != hyp[j - 1]))
    pairs, i, j = [], n, m
    while i > 0 or j > 0:
        if i > 0 and j > 0 and d[i][j] == d[i - 1][j - 1] + (ref[i - 1] != hyp[j - 1]):
            pairs.append((ref[i - 1], hyp[j - 1]))
            i, j = i - 1, j - 1
        elif i > 0 and d[i][j] == d[i - 1][j] + 1:
            pairs.append((ref[i - 1], None))
            i -= 1
        else:
            pairs.append((None, hyp[j - 1]))
            j -= 1
    return d[n][m], pairs[::-1]


def wav_info(path):
    """(duration, true end of speech): the end of the last 32 ms frame above -45 dBFS."""
    with wave.open(str(path)) as w:
        rate, frames = w.getframerate(), w.readframes(w.getnframes())
    samples = struct.unpack(f"<{len(frames) // 2}h", frames)
    size, last = int(rate * 0.032), 0
    for k in range(0, len(samples) - size + 1, size):
        rms = math.sqrt(sum((s / 32768) ** 2 for s in samples[k:k + size]) / size)
        if 20 * math.log10(max(rms, 1e-7)) >= -45:
            last = k + size
    return len(samples) / rate, last / rate


def make_clip(work, voice, clip_id, say_text):
    path = work / f"{voice.lower()}-{clip_id}.wav"
    if not path.exists():
        subprocess.run(["say", "-v", voice, "-o", str(path), "--data-format=LEI16@16000",
                        f"[[slnc 300]] {say_text} [[slnc 1500]]"], check=True)
    return path


def reader(stream, q, tag):
    for line in stream:
        q.put((tag, line.rstrip("\n")))
    q.put((tag, None))


def wait_for(q, want, timeout, seen):
    """Reads listen lines until one satisfies `want`; every line read is appended to `seen`."""
    end = time.monotonic() + timeout
    while True:
        try:
            tag, line = q.get(timeout=max(0.01, end - time.monotonic()))
        except queue.Empty:
            raise SystemExit(f"timed out waiting; last lines: {seen[-3:]}")
        if line is None:
            raise SystemExit(f"{tag} ended; last lines: {seen[-3:]}")
        obj = json.loads(line)
        seen.append(obj)
        if want(obj):
            return obj


def study(lines, ref_text, true_end):
    updates = [l for l in lines if "event" not in l]
    final = next(l for l in updates if l["final"])
    hyp = normalize(final["confirmed"])
    ref = normalize(ref_text)
    errors, pairs = align(ref, hyp)
    letters = [(r, h) for r, h in pairs if r in LETTERS]

    # The first line in which each word is confirmed, against that word's end as the line gives it.
    delays, monotonic, previous = [], True, ""
    for i in range(len(final["words"])):
        for l in updates:
            if len(l["confirmed"].split()) > i:
                delays.append(round(l["t"] - l["words"][i]["end"], 3))
                break
    for l in updates:
        if not l["final"] and not l["confirmed"].startswith(previous):
            monotonic = False
        if not l["final"]:
            previous = l["confirmed"]

    ends = [l["t"] for l in lines if l.get("event") == "end_of_speech"]
    n_words = len(final["words"])
    last_confirmed = next((l["t"] for l in updates if n_words and len(l["confirmed"].split()) >= n_words), None)
    return {
        "heard": final["confirmed"],
        "ref_words": len(ref), "errors": errors,
        "letters": len(letters), "letters_right": sum(r == h for r, h in letters),
        "letter_misses": [f"{r}->{h}" for r, h in letters if r != h],
        "word_delays": delays,
        "confirmed_only_grows": monotonic,
        "speech_end": round(true_end, 3),
        "last_word_after_speech_end": None if last_confirmed is None else round(last_confirmed - true_end, 3),
        "end_of_speech_after_speech_end": [round(t - true_end, 3) for t in ends],
        "false_ends": sum(t < true_end for t in ends),
        "live_updates": sum(not l["final"] for l in updates),
    }


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--no-boost", action="store_true")
    p.add_argument("--work", help="where the clips and the socket go (default: a new temporary folder)")
    p.add_argument("--out")
    a = p.parse_args()
    boost = not a.no_boost
    work = Path(a.work or tempfile.mkdtemp(prefix="voice-live-"))
    work.mkdir(parents=True, exist_ok=True)
    spec = json.loads((HERE / "clips.json").read_text())

    clips = []
    for voice in spec["voices"]:
        for s in spec["sentences"]:
            clips.append({"voice": voice, "clip": s["id"], "kind": "sentence", "pause": s.get("pause", False),
                          "text": s["text"], "path": make_clip(work, voice, s["id"], s["say"])})
        for c in range(ord("A"), ord("Z") + 1):
            letter, tmpl = chr(c), spec["single_letter"]
            clips.append({"voice": voice, "clip": f"point-{letter}", "kind": "letter",
                          "text": tmpl["text"].replace("{L}", letter),
                          "path": make_clip(work, voice, f"point-{letter}", tmpl["say"].replace("{L}", letter))})

    sock = work / "voice.sock"
    sock.unlink(missing_ok=True)
    # voice-check's log is block-buffered into a pipe, so the socket appearing is the sign it serves.
    serve = subprocess.Popen([str(VOICE_CHECK), "--serve", str(sock), "--serve-for", "3600", "--clips"]
                             + [str(c["path"]) for c in clips],
                             stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        deadline = time.monotonic() + 600
        while not sock.exists():
            if serve.poll() is not None or time.monotonic() > deadline:
                raise SystemExit("voice-check stopped before serving")
            time.sleep(0.2)

        args = [str(VOICE), "listen", "--app", "Measure", "--live"] + (["--boost", str(HERE / "words.txt")] if boost else [])
        t0 = time.monotonic()
        listen = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                                  bufsize=1, env={**os.environ, "VOICE_LAYER_SOCKET": str(sock)})
        q = queue.Queue()
        threading.Thread(target=reader, args=(listen.stdout, q, "voice listen"), daemon=True).start()
        seen = []
        ready = wait_for(q, lambda o: o.get("event") == "ready", 900, seen)
        ready_s = time.monotonic() - t0
        print(f"ready after {ready_s:.2f} s: {ready}", file=sys.stderr)

        results = []
        for c in clips:
            duration, true_end = wav_info(c["path"])
            lines = []
            listen.stdin.write("start\n")
            listen.stdin.flush()
            wait_for(q, lambda o: o.get("event") in ("start", "error"), 30, lines)
            started = time.monotonic()
            # The clip plays at speaking speed from the take's start; stop once all of it has played, as a recording's
            # end stopped scratch-ear.
            while time.monotonic() - started < duration:
                try:
                    tag, line = q.get(timeout=max(0.01, duration - (time.monotonic() - started)))
                    lines.append(json.loads(line))
                except queue.Empty:
                    pass
            listen.stdin.write("stop\n")
            listen.stdin.flush()
            wait_for(q, lambda o: o.get("final") is True or o.get("event") == "error", 60, lines)
            r = study(lines, c["text"], true_end)
            results.append({k: v for k, v in c.items() if k != "path"} | r)
            if c["kind"] == "sentence" or r["letter_misses"]:
                print(f"{c['voice']:8} {c['clip']:12} {r['heard']!r}  delays {r['word_delays']}  "
                      f"eos {r['end_of_speech_after_speech_end']}", file=sys.stderr)
        listen.stdin.write("quit\n")
        listen.stdin.close()
        listen.wait(30)
    finally:
        serve.kill()

    sentences = [r for r in results if r["kind"] == "sentence"]
    all_delays = [d for r in sentences for d in r["word_delays"]]
    last = [r["last_word_after_speech_end"] for r in sentences if r["last_word_after_speech_end"] is not None]
    eos = [r["end_of_speech_after_speech_end"][-1] for r in sentences if r["end_of_speech_after_speech_end"]]

    def pct(xs, q):
        xs = sorted(xs)
        return xs[min(len(xs) - 1, int(q * len(xs)))]

    summary = {
        "boost": boost,
        "ready_s": round(ready_s, 2),
        "word_error_sentences": round(sum(r["errors"] for r in sentences) / sum(r["ref_words"] for r in sentences), 4),
        "word_errors_sentences": f"{sum(r['errors'] for r in sentences)}/{sum(r['ref_words'] for r in sentences)}",
        "letters_in_sentences": f"{sum(r['letters_right'] for r in sentences)}/{sum(r['letters'] for r in sentences)}",
        "letters_alone": f"{sum(r['letters_right'] for r in results if r['kind'] == 'letter')}/"
                         f"{sum(r['letters'] for r in results if r['kind'] == 'letter')}",
        "letters_alone_by_voice": {v: f"{sum(r['letters_right'] for r in results if r['kind'] == 'letter' and r['voice'] == v)}/"
                                      f"{sum(r['letters'] for r in results if r['kind'] == 'letter' and r['voice'] == v)}"
                                   for v in spec["voices"]},
        "letter_misses": [f"{r['voice']} {r['clip']}: {m}" for r in results for m in r["letter_misses"]],
        "word_to_confirmed_s": {"median": statistics.median(all_delays), "p90": pct(all_delays, 0.9), "max": max(all_delays),
                                "words": len(all_delays)},
        "last_word_after_speech_end_s": {"median": statistics.median(last), "max": max(last)},
        "end_of_speech_after_speech_end_s": {"median": statistics.median(eos), "max": max(eos)},
        "missed_ends": sum(not r["end_of_speech_after_speech_end"] for r in sentences),
        "false_ends": sum(r["false_ends"] for r in sentences),
        "confirmed_only_grows": all(r["confirmed_only_grows"] for r in results),
        "sentences_with_live_lines": f"{sum(r['live_updates'] > 0 for r in sentences)}/{len(sentences)}",
    }
    print(json.dumps(summary, indent=2))
    if a.out:
        Path(a.out).write_text(json.dumps({"summary": summary, "clips": results}, indent=2))
    ok = summary["confirmed_only_grows"] and summary["false_ends"] == 0 and summary["missed_ends"] == 0
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
