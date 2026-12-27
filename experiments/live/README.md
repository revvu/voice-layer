# Live words on recorded speech

How well, and how soon, `voice listen --live` writes words while a person talks: word error, single letters, and the delay from a word's end to the line that confirms it.
The listener's code and these clips come from 3D Scratch's scratch-ear, which measured 1.7% word error, 38 of 52 letters said alone, and a median of 0.39 s (90th percentile 0.65 s) from a word's end to its confirmed line; this re-measures them inside Voice.

## What runs

`measure.py` drives the path an app uses, with a file for the microphone:

1. It speaks each clip in `clips.json` with `say -v Samantha` (US English) and `say -v Daniel` (British English) at 16 kHz: 12 sentences and 26 clips of "point" and one letter per voice, each ending in 1.5 s of silence.
2. `voice-check --serve` serves Voice's attach socket with Voice's own Attach and live speech to text; each take plays the next clip into the frame sink at speaking speed.
3. `voice listen --app Measure --live --boost words.txt` sends `start`, then `stop` once the clip has played, and the script reads the lines.

`words.txt` is 3D Scratch's word list: the letters A to Z and its command words.
The microphone is never opened: its permission prompt hangs a Mac with nobody at it.

## How to run

From `app/`:

```sh
swift build -c release --product voice-check && swift build -c release --product voice-cli
python3 -I ../experiments/live/measure.py --out ../experiments/live/raw/boost.json
python3 -I ../experiments/live/measure.py --no-boost --out ../experiments/live/raw/no-boost.json
```

Each run takes about six minutes and exits 1 on a false or missed end of speech, or confirmed text that shrank.
The findings are in [RESULTS.md](RESULTS.md); `raw/` holds every clip's heard text, delays and end-of-speech times.
