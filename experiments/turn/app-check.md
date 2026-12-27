# The app's hands-free path on his clips

Silero VAD at 0.7 on 32 ms chunks decides speech; a turn starts after 0.3 s of it; at 0.2 s of quiet Smart Turn v3.2 is asked once whether the turn is complete, a yes ends it, and 4 s of quiet ends it anyway.
Run through voice-check `--converse --level 2`, the app's own listener, on each mic's 20 padded clips (each clip plus 5 s of that mic's room clip) and b03 looped to 30 s; made by `app_check.py`, from `raw/app-converse.jsonl`.

voice-check reports the first turn per clip, so an early cut shows as a first turn ending more than 0.05 s before his last word in labels.json. The last column is voice-check's own count of ends decided before its loudness end (the last sound above -45 dBFS), which the room padding pushes seconds past his last word, so it is shown but not scored. The Dec 4 shipped row is from `raw/shipped-converse.jsonl`, scored the same way.

## Airpods

| Path | Found | Missed | False turns | Start lag (median) | End delay median / max | Never ended | Early cuts | b03 looped 30 s |
|---|---|---|---|---|---|---|---|---|
| Dec 4 shipped (loudness line, 0.7 s pause) | 16/18 | s01, s02 | 0 (none) | 0.01 s | 0.68 s / 0.81 s | 0 (none) | 4 (p01, p02, p03, p04) | no turn |
| **this build** (Silero 0.7, Smart Turn) | 18/18 | none | 0 (none) | 0.00 s | 0.28 s / 4.02 s | 0 (none) | 1 (p01) | no turn |

- Pass: every scored speech clip found (18/18).
- **Fail**: no pause clip (p01 to p04) cut early (p01).
- Pass: no turn open while b03's media plays (30 s loop: no turn).

| Clip | His speech | First turn | Ends before voice-check's loudness end |
|---|---|---|---|
| z01 | – | no turn | 0 |
| q01 | 3.53–5.23 s | 3.58–5.57 s | 0 |
| q02 | 3.23–4.49 s | 3.24–4.78 s | 0 |
| q03 | 2.16–4.26 s | 2.22–4.46 s | 1 |
| n01 | 2.26–4.69 s | 2.27–4.96 s | 0 |
| n02 | 2.89–4.43 s | 2.83–4.72 s | 0 |
| n03 | 2.98–4.26 s | 2.98–4.61 s | 0 |
| p01 | 2.52–8.99 s | 2.53–4.36 s | 1 |
| p02 | 2.68–9.19 s | 2.68–9.50 s | 0 |
| p03 | 2.46–6.18 s | 2.49–6.42 s | 0 |
| p04 | 3.58–11.07 s | 3.50–11.34 s | 0 |
| s01 | 2.36–2.62 s | 2.37–2.94 s | 0 |
| s02 | 1.86–2.67 s | 1.80–2.95 s | 0 |
| x01 | 1.87–4.25 s | 1.78–8.27 s | 0 |
| x02 | 1.27–2.61 s | 1.32–2.86 s | 0 |
| x03 | 2.82–5.75 s | 2.78–6.01 s | 0 |
| x04 | 2.81–4.57 s | 2.78–4.90 s | 0 |
| b01 | 1.71–3.33 s | 1.74–3.60 s | 0 |
| b02 | 1.68–2.71 s | 2.12–3.01 s | 0 |
| b03 | – | no turn | 0 |
| b03-loop30 | – | no turn | 0 |

## Laptop

| Path | Found | Missed | False turns | Start lag (median) | End delay median / max | Never ended | Early cuts | b03 looped 30 s |
|---|---|---|---|---|---|---|---|---|
| Dec 4 shipped (loudness line, 0.7 s pause) | 10/16 | p01, p04, s01, s02, x02, x04 | 1 (b03) | 0.04 s | 0.38 s / 0.70 s | 0 (none) | 2 (p02, p03) | 1 turn(s), open 27.8 s, **never ended** |
| **this build** (Silero 0.7, Smart Turn) | 16/16 | none | 1 (b03) | 0.03 s | 0.31 s / 4.05 s | 0 (none) | 0 (none) | 1 turn(s), open 4.7 s, ended |

- Pass: every scored speech clip found (16/16).
- Pass: no pause clip (p01 to p04) cut early (none).
- **Fail**: no turn open while b03's media plays (30 s loop: 1 turn(s), open 4.7 s, ended).
- Not scored (labels.json's `fixed`, his words not locatable under the media): b01 (1), b02 (1).

| Clip | His speech | First turn | Ends before voice-check's loudness end |
|---|---|---|---|
| z01 | – | no turn | 0 |
| q01 | 1.59–3.45 s | 1.66–3.81 s | 1 |
| q02 | 2.44–3.65 s | 2.48–3.88 s | 1 |
| q03 | 1.44–4.01 s | 1.49–8.02 s | 0 |
| n01 | 1.29–3.56 s | 1.32–3.91 s | 0 |
| n02 | 1.97–3.70 s | 2.03–3.95 s | 1 |
| n03 | 1.59–2.98 s | 1.58–3.28 s | 1 |
| p01 | 2.12–8.15 s | 2.16–8.40 s | 1 |
| p02 | 1.76–6.40 s | 1.78–6.68 s | 0 |
| p03 | 2.08–6.65 s | 2.12–6.86 s | 1 |
| p04 | 1.98–6.39 s | 1.99–10.44 s | 0 |
| s01 | 1.32–1.55 s | 1.35–1.93 s | 1 |
| s02 | 1.61–2.40 s | 1.58–2.54 s | 1 |
| x01 | 1.30–3.09 s | 1.29–3.40 s | 0 |
| x02 | 1.43–2.63 s | 1.52–2.87 s | 0 |
| x03 | 2.41–4.58 s | 2.54–4.91 s | 0 |
| x04 | 1.45–3.47 s | 1.46–3.79 s | 1 |
| b01 | – | 8.25–15.77 s | 1 |
| b02 | – | 0.98–2.30 s | 1 |
| b03 | – | 0.95–5.53 s | 1 |
| b03-loop30 | – | 0.90–5.57 s | 1 |

## Why the misses

- airpods p01: his longest pause is 2.06 s, inside the fallback, so Smart Turn said finished. Whether it does is a coin flip: shifting the clip by 0 to 30 ms, in 16 steps, cuts it in 8 of them, since Smart Turn's answer at that pause swings across 0.5 with where the 32 ms frames fall (from below 0.3 to 0.74 across 8 shifts; 0.805 in this run). Raising the 0.5 cutoff to 0.8 would save it but make about 1 in 12 real ends wait the full 4 s.
- laptop b03 loop: Silero's probability on this media sits near 0.7. The run feeds every clip to one listener, as the app hears a video start in a quiet room, so Silero's state carries over from the clip before; Silero's own Python package on the same audio with the same carried state crosses 0.7 for 0.74 s at 0.93 s, and from a fresh state never crosses it for long enough to start a turn. The bench runs each clip from a fresh state.

## Verdict

**Misses his bar**: see the failed lines above. The author chose on Dec 7 to ship with these misses, keeping Smart Turn's cutoff at 0.5: against the Dec 4 shipped path it finds every clip, cuts fewer pauses and ends the media turn instead of holding it open.
