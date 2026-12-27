# Results: live words on say's voices

Measured on an Apple-silicon Mac, December 2026, with `measure.py` (README.md): 24 sentences and 52 one-letter clips, every take through Voice's socket at speaking speed.

| Measure | With `--boost words.txt` | Without boosting | scratch-ear, for comparison |
| --- | --- | --- | --- |
| Word error, sentences | 1.7% (3 of 176 words) | 2.3% (4 of 176) | 1.7% |
| Letters inside sentences | 97 of 98 | 97 of 98 | 97 of 98 |
| A letter alone after "point" | 38 of 52 (Samantha 25, Daniel 13) | 38 of 52 | 38 of 52 (Samantha 24, Daniel 14) |
| From a word's end (as the model times it) to the line confirming it | median 0.41 s, 90th percentile 0.71 s, worst 0.82 s (175 words) | median 0.40 s, 90th percentile 0.71 s | median 0.39 s, 90th percentile 0.65 s, worst 0.81 s |
| From the true end of speech to the line confirming the last word | median 0.52 s, worst 0.88 s | median 0.52 s, worst 0.89 s | median 0.50 s, worst 0.84 s |
| End-of-speech line after the true end of speech | 0.70 s on every sentence, no false ends, none missed | the same | median 0.71 s, worst 0.72 s |
| Sentences that sent words before `stop` | 24 of 24 | 24 of 24 | |
| Confirmed text only grew | on every take | on every take | on every take |
| `ready` after the listen opened, models cached | 0.49 s | 0.22 s | about 0.5 s |

What it shows:

- Inside Voice the listener writes as well as scratch-ear did on its own; boosting lowers word error from 2.3% to 1.7% and changes no letter.
- Words arrive about 0.02 to 0.06 s later than in scratch-ear: voice-check's stand-in for the microphone hands audio over in 100 ms buffers, where scratch-ear fed 32 ms blocks.
- Short clips are the weak spot, as before: Daniel's "point H" came out as "Connect age" and "point S" as "Coinbase". Within a sentence, letters were reliable.
- One Daniel clip ("point M") sent its end-of-speech line 0.99 s before the clip's last loud frame: say left a pause between "point" and "M" long enough for the 0.7 s rule. Only sentences count for false ends, as in scratch-ear.
- These are synthetic voices on clean audio; nobody has spoken to the live listen through a microphone yet.
