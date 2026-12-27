# Turn detection on the author's own clips

Made by `report.py` from `raw/*.jsonl` and `labels.json`; the tables are computed, never typed.
README.md says how to run the bench, and names each option's version and licence.

## Bottom line

**Is anyone speaking.**
The shipped loudness line (-45 dBFS) misses six of his sixteen laptop clips: two short ones, both quiet pause clips and two not-for-Voice remarks never start a turn.
Through AirPods it misses only the two short clips.
Every model-based detector finds all of them on both mics (except WebRTC mode 3, which misses one short clip, and Apple's 3 s window, which misses one or two), at 0.04 of real time or less on one core.
Silero at 0.7 (tuned) is the cleanest: every clip found on both mics, no false turn, and no turn at all on background media.
Silero at the app's 256 ms chunks also finds every clip, so the chunk size alone does not explain why the earlier Silero level rejected his speech; that row is an emulation (the highest of eight 32 ms scores), not FluidAudio's own model.
Silero run through sherpa-onnx, the runtime its Swift package shares, finds the same clips with the same false turns as the Python package at 0.5, once both use the same model file, with turns starting and ending about 0.05 s later.

**Has he finished.**
Every pause clip holds at least one pause longer than the app's 0.7 s rule: up to 1.74 s on the laptop and 3.64 s on AirPods.
So nearly every detector behind that rule cuts the pause clips, whichever hears best; TEN at 0.3 cuts none on the laptop only by holding every turn open longer (1.4 s median end).
Smart Turn on top of TEN, which asks a turn model at 0.2 s of silence and ends at 3 s whatever it says, is the only option that cuts no AirPods clip, ending a turn 0.60 s after his last word (median; the shortest of the Dec 4 options, before Smart Turn on Silero's 0.28 s); on the laptop it cuts one and once waits 3.75 s.
Smart Turn on Silero at 0.7 (5 Dec) cuts no laptop clip and ends turns sooner (0.27 s median), but cuts two AirPods pause clips: Smart Turn said "finished" in p03's 1.1 s pause, and p04's 3.6 s pause outlasts the 3 s fallback.
Neither pair meets his bar on both mics; Silero's is the nearer (the section "Recommended pair").

**Background media.**
On the laptop the shipped line starts a turn on b03's media and never ends it while the media plays: in the 30 s loop the turn stays open until the audio itself stops.
Silero at 0.7 starts no turn on it at all.

**Is it meant for Voice.**
None of the three wakes on more than one of his six named clips per mic, and none of them ever wakes on a remark not meant for Voice.
The limit is hearing the name, not deciding: the app's recogniser (Parakeet) wrote "Brindle" for only one of his five Brindle clips per mic, and the keyword spotter never hears it (it does hear Clock on both mics).
Jev's answer to "is this said to Voice Layer?" does separate his clips: up to 0.93 on for-Voice clips (10 of 12 at 0.5 or more on AirPods, 6 of 11 on the laptop) against at most 0.25 on remarks not meant for Voice.
But Jev also has to name an open app, and it answered "none" on all but two for-Voice clips per mic, so those turns were dropped.
Each Jev call took about 0.1 s and costs about two thousandths of a cent.
The section "Wake fixes" (5 Dec) measures the fixes: the name check first and then Jev's "said to Voice?" answer, with a turn that names no app going to the active app, sends 4 of 6 named laptop clips to the right app, with no false wake; a recogniser given the names adds at most one clip.

**The log.**
The last section explains why the laptop log showed no Voice line: the lines were most likely there, redacted.

## How to read the tables

- Every option ran on the same 40 clips, 20 through AirPods and 20 through the laptop's microphone, each followed by 5 s of that mic's own room sound (its z01 clip), so a turn ends, or fails to, as in the room.
- Truth is labels.json: the first and last word of the script he read, from forced alignment, checked by eye.
- Every detector goes through one copy of the app's end rule (0.3 s of voice starts a turn, 0.7 s without voice ends it), so the rows compare hearing, not timers. The shipped app path row is voice-check itself; the `level @ -45` row is the Python copy, and the parity test shows they agree to the frame.
- **Found**: a turn overlaps his labelled speech. **False turns**: a turn on a clip with no speech of his (z01 room, b03 media), or wholly outside his speech. **Start lag**: turn start minus his first word. **End delay**: when the turn ended minus his last word; the pause rule alone puts it near 0.7 s. **Never ended**: the turn was still open at the end of the room-sound tail. **Early cuts**: a turn ended while he still had words to say (the pause clips p01 to p04 test this). **b03 looped 30 s**: background media alone for 30 s; does a turn start, and does it ever end.
- A row marked tuned had one setting chosen on these same clips (fewest misses, false turns, early cuts and never-ended turns, then the shortest median end delay); it flatters itself.
- Speed is the real-time factor on the server (an M1 Pro): processing time over audio time, one core, Python. The shipped path runs in real time inside the app.
- The shipped app path reports only its first turn per clip, so its false turns and early cuts can only be undercounted.

## Is anyone speaking, and have you finished: airpods

| Option | Found | Missed | False turns | Start lag (median) | End delay median / max | Never ended | Early cuts | b03 looped 30 s | Speed (RTF) |
|---|---|---|---|---|---|---|---|---|---|
| **shipped app path** (voice-check, level -45 dBFS) | 16/18 | s01, s02 | 0 (none) | 0.01 s | 0.68 s / 0.81 s | 0 (none) | 4 (p01, p02, p03, p04) | no turn | real time |
| level @ -45 | 16/18 | s01, s02 | 0 (none) | 0.01 s | 0.69 s / 0.79 s | 0 (none) | 6 (p01, p02, p03, p04) | no turn | <0.0001 |
| level @ -57 (tuned) | 18/18 | none | 0 (none) | -0.01 s | 0.73 s / 0.94 s | 0 (none) | 5 (p01, p02, p04) | no turn | <0.0001 |
| webrtc-0 @ 0.5 | 18/18 | none | 4 (p01, p02, p03, p04) | -0.04 s | 1.05 s / 2.44 s | 0 (none) | 4 (p01, p02, p04) | 1 turn(s), open 1.3 s, ended | 0.0001 |
| webrtc-1 @ 0.5 | 18/18 | none | 4 (p01, p02, p03, p04) | -0.04 s | 1.05 s / 2.44 s | 0 (none) | 4 (p01, p02, p04) | 1 turn(s), open 1.3 s, ended | 0.0001 |
| webrtc-2 @ 0.5 | 18/18 | none | 0 (none) | -0.03 s | 0.88 s / 1.14 s | 0 (none) | 4 (p01, p02, p04) | no turn | 0.0001 |
| webrtc-3 @ 0.5 | 17/18 | s01 | 0 (none) | -0.01 s | 0.79 s / 0.93 s | 0 (none) | 6 (p01, p02, p03, p04) | no turn | 0.0001 |
| silero @ 0.5 | 18/18 | none | 0 (none) | -0.00 s | 0.79 s / 0.86 s | 0 (none) | 5 (p01, p02, p04) | no turn | 0.0054 |
| silero @ 0.7 (tuned) | 18/18 | none | 0 (none) | 0.00 s | 0.75 s / 0.83 s | 0 (none) | 5 (p01, p02, p04) | no turn | 0.0054 |
| silero-256ms @ 0.5 | 18/18 | none | 0 (none) | -0.15 s | 0.95 s / 1.11 s | 0 (none) | 5 (p01, p02, p04) | no turn | 0.0033 |
| silero-256ms @ 0.7 (tuned) | 18/18 | none | 0 (none) | -0.15 s | 0.95 s / 1.11 s | 0 (none) | 5 (p01, p02, p04) | no turn | 0.0033 |
| sherpa-silero @ 0.5 | 18/18 | none | 0 (none) | 0.06 s | 0.82 s / 0.90 s | 0 (none) | 5 (p01, p02, p04) | no turn | 0.0041 |
| ten @ 0.5 | 18/18 | none | 0 (none) | 0.01 s | 0.82 s / 1.58 s | 0 (none) | 5 (p01, p02, p04) | no turn | 0.0130 |
| ten @ 0.3 (tuned) | 18/18 | none | 1 (x04) | -0.02 s | 1.68 s / 2.30 s | 0 (none) | 3 (p01, p02, p04) | no turn | 0.0130 |
| apple-sound @ 0.5 | 17/18 | s01 | 1 (s01) | 0.18 s | 3.29 s / 4.32 s | 0 (none) | 1 (p04) | no turn | 0.0356 |
| apple-sound-0.5s @ 0.5 | 18/18 | none | 0 (none) | 0.03 s | 1.01 s / 1.17 s | 0 (none) | 6 (p01, p02, p04) | no turn | 0.0426 |
| smart-turn+silero @ 0.7 | 18/18 | none | 0 (none) | 0.00 s | 0.28 s / 0.35 s | 0 (none) | 3 (p03, p04, x01) | no turn | 0.0018 |
| smart-turn+ten @ 0.3 | 18/18 | none | 2 (p04, x04) | -0.02 s | 0.60 s / 1.17 s | 0 (none) | 0 (none) | no turn | 0.0017 |

## Is anyone speaking, and have you finished: laptop

| Option | Found | Missed | False turns | Start lag (median) | End delay median / max | Never ended | Early cuts | b03 looped 30 s | Speed (RTF) |
|---|---|---|---|---|---|---|---|---|---|
| **shipped app path** (voice-check, level -45 dBFS) | 10/16 | p01, p04, s01, s02, x02, x04 | 1 (b03) | 0.04 s | 0.38 s / 0.70 s | 0 (none) | 2 (p02, p03) | 1 turn(s), open 27.8 s, **never ended** | real time |
| level @ -45 | 10/16 | p01, p04, s01, s02, x02, x04 | 1 (b03) | 0.09 s | 0.39 s / 0.69 s | 0 (none) | 3 (p02, p03) | 1 turn(s), open 27.8 s, **never ended** | <0.0001 |
| level @ -57 (tuned) | 15/16 | s01 | 1 (b03) | 0.00 s | 0.73 s / 0.79 s | 0 (none) | 5 (p01, p02, p03, p04) | 1 turn(s), open 29.8 s, **never ended** | <0.0001 |
| webrtc-0 @ 0.5 | 16/16 | none | 1 (b03) | -0.14 s | 1.03 s / 1.47 s | 0 (none) | 4 (p01, p03, p04) | 1 turn(s), open 30.0 s, **never ended** | 0.0001 |
| webrtc-1 @ 0.5 | 16/16 | none | 1 (b03) | -0.14 s | 1.03 s / 1.47 s | 0 (none) | 4 (p01, p03, p04) | 1 turn(s), open 30.0 s, **never ended** | 0.0001 |
| webrtc-2 @ 0.5 | 16/16 | none | 1 (b03) | -0.00 s | 0.82 s / 0.94 s | 0 (none) | 4 (p01, p03, p04) | 1 turn(s), open 30.0 s, **never ended** | 0.0001 |
| webrtc-3 @ 0.5 | 15/16 | s01 | 1 (b03) | 0.03 s | 0.67 s / 0.82 s | 0 (none) | 5 (p01, p02, p03, p04) | 1 turn(s), open 30.0 s, **never ended** | 0.0001 |
| silero @ 0.5 | 16/16 | none | 1 (b03) | 0.02 s | 0.77 s / 0.89 s | 0 (none) | 5 (p01, p02, p03, p04) | 1 turn(s), open 1.2 s, ended | 0.0054 |
| silero @ 0.7 (tuned) | 16/16 | none | 0 (none) | 0.02 s | 0.75 s / 0.85 s | 0 (none) | 5 (p01, p02, p03, p04) | no turn | 0.0054 |
| silero-256ms @ 0.5 | 16/16 | none | 1 (b03) | -0.08 s | 0.98 s / 1.07 s | 0 (none) | 4 (p01, p03, p04) | 1 turn(s), open 1.5 s, ended | 0.0033 |
| silero-256ms @ 0.7 (tuned) | 16/16 | none | 0 (none) | -0.06 s | 0.94 s / 1.05 s | 0 (none) | 4 (p01, p03, p04) | no turn | 0.0033 |
| sherpa-silero @ 0.5 | 16/16 | none | 1 (b03) | 0.08 s | 0.82 s / 0.98 s | 0 (none) | 5 (p01, p02, p03, p04) | 1 turn(s), open 1.3 s, ended | 0.0041 |
| ten @ 0.5 | 16/16 | none | 1 (b03) | 0.02 s | 1.16 s / 1.38 s | 0 (none) | 4 (p01, p03, p04) | 4 turn(s), open 7.4 s, **never ended** | 0.0130 |
| ten @ 0.3 (tuned) | 16/16 | none | 1 (b03) | 0.01 s | 1.43 s / 2.23 s | 0 (none) | 0 (none) | 1 turn(s), open 30.0 s, **never ended** | 0.0130 |
| apple-sound @ 0.5 | 14/16 | s01, s02 | 2 (p01, s02) | 0.73 s | 3.43 s / 4.10 s | 0 (none) | 1 (p04) | no turn | 0.0356 |
| apple-sound-0.5s @ 0.5 | 16/16 | none | 0 (none) | 0.06 s | 0.85 s / 1.05 s | 0 (none) | 7 (p01, p02, p03, p04) | no turn | 0.0426 |
| smart-turn+silero @ 0.7 | 16/16 | none | 0 (none) | 0.02 s | 0.27 s / 0.38 s | 0 (none) | 0 (none) | no turn | 0.0018 |
| smart-turn+ten @ 0.3 | 16/16 | none | 1 (b03) | 0.01 s | 0.94 s / 3.75 s | 0 (none) | 1 (p01) | 1 turn(s), open 30.0 s, **never ended** | 0.0017 |

Not scored on this mic: b01, b02. His words there could not be located under the media (labels.json's `fixed`), so no option is scored on them; the raw lines keep their segments.

## The shipped loudness line on each laptop clip

Clip times; from voice-check's converse run on the padded laptop clips (`raw/shipped-converse.jsonl`).

| Clip | Kind | His speech (label) | Segment started | Segment ended | Shipped line's verdict |
|---|---|---|---|---|---|
| z01 | room | none | no | – | correctly silent |
| q01 | quiet | 1.59–3.45 s | yes, at 2.09 s | yes, at 3.85 s | starts and ends |
| q02 | quiet | 2.44–3.65 s | yes, at 2.48 s | yes, at 4.27 s | starts and ends |
| q03 | quiet | 1.44–4.01 s | yes, at 1.48 s | yes, at 4.49 s | starts and ends |
| n01 | normal | 1.29–3.56 s | yes, at 2.18 s | yes, at 4.26 s | starts and ends |
| n02 | normal | 1.97–3.70 s | yes, at 2.77 s | yes, at 3.92 s | starts and ends |
| n03 | normal | 1.59–2.98 s | yes, at 1.59 s | yes, at 3.61 s | starts and ends |
| p01 | pause | 2.12–8.15 s | no | – | never starts |
| p02 | pause | 1.76–6.40 s | yes, at 1.79 s | yes, at 2.98 s | cut him off mid-speech |
| p03 | pause | 2.08–6.65 s | yes, at 2.12 s | yes, at 3.79 s | cut him off mid-speech |
| p04 | pause | 1.98–6.39 s | no | – | never starts |
| s01 | short | 1.32–1.55 s | no | – | never starts |
| s02 | short | 1.61–2.40 s | no | – | never starts |
| x01 | not-for-voice | 1.30–3.09 s | yes, at 1.28 s | yes, at 3.46 s | starts and ends |
| x02 | not-for-voice | 1.43–2.63 s | no | – | never starts |
| x03 | not-for-voice | 2.41–4.58 s | yes, at 2.55 s | yes, at 4.72 s | starts and ends |
| x04 | not-for-voice | 1.45–3.47 s | no | – | never starts |
| b01 | noise | not locatable | yes, at 8.19 s | yes, at 16.16 s | starts and ends |
| b02 | noise | not locatable | yes, at 0.23 s | yes, at 3.08 s | starts and ends |
| b03 | noise | none | yes, at 2.25 s | yes, at 8.11 s | false turn |
| b03-loop30 | noise, looped 30 s | none | yes, at 2.25 s | no (only when voice-check's digital silence began) | never ends in the room |

## Is it meant for Voice

Each clip runs through the app's own wake path (voice-check --wake, with apps named Brindle and Clock open; each clip in its own run, followed twice by the room clip, so every decision is filed under the clip it heard; a clip wakes if any of its segments does) or through the keyword spotter. Named clips: q01, q03, n01, n02, p01, b01 (n02 names Clock, the rest Brindle). Unnamed for-Voice clips: q02, n03, p02, p03, p04, s01, s02, b02. Not for Voice: x01 to x04 (x03 says Brindle mid-sentence). No speech: z01, b03. A clip the detector never turned into a segment cannot wake anything in the app's path, so its misses include the hearing misses above. Decided after his speech ends: from the app's own wake line (the decision's time after the detected end) plus the detected end's delay; for the keyword spotter, its first hit minus his last word (negative: it fired while he was still speaking, in 0.1 s steps).

| Method | Setting | Mic | Wakes on named (6) | Wakes on unnamed for-Voice (8) | False wakes, not for Voice (4) | False wakes, no speech (2) | Wrong app | Decided after his speech ends (median) | Cost and speed |
|---|---|---|---|---|---|---|---|---|---|
| shipped name check | default | airpods | 1 (missed: q01, q03, n01, p01, b01) | 0 (none); drops these by design | 0 (none) | 0 (none) | 0 (none) | 0.81 s | free (on the Mac) |
| shipped name check | default | laptop | 1 (missed: q01, n01, n02, p01, b01) | 0 (none); drops these by design | 0 (none) | 0 (none) | 0 (none) | 0.59 s | free (on the Mac) |
| Jev (shipped, very cheap API) | default | airpods | 1 (missed: q01, q03, n01, p01, b01) | 1 (b02) | 0 (none) | 0 (none) | 0 (none) | 0.86 s | 22 calls, 452 input tokens median, $0.0000190 a call |
| Jev (shipped, very cheap API) | default | laptop | 1 (missed: q01, q03, n01, p01, b01) | 0 (none) | 0 (none) | 0 (none) | 0 (none) | 0.40 s | 15 calls, 452 input tokens median, $0.0000190 a call |
| sherpa-onnx keyword spotter | threshold 0.25 (default) | airpods | 1 (missed: q01, q03, n01, p01, b01) | 0 (none); drops these by design | 0 (none) | 0 (none) | 0 (none) | -0.73 s | free (on the Mac), RTF 0.0155 |
| sherpa-onnx keyword spotter | threshold 0.25 (default) | laptop | 1 (missed: q01, q03, n01, p01, b01) | 0 (none); drops these by design | 0 (none) | 0 (none) | 0 (none) | -0.90 s | free (on the Mac), RTF 0.0155 |

- shipped name check, airpods: p01, p02 still had a decision in its last room-sound trailer, so a later segment of it may be missing.
- Jev (shipped, very cheap API), airpods: p01, p02 still had a decision in its last room-sound trailer, so a later segment of it may be missing.
- Jev's first answer to "said to Voice Layer?", airpods: for-Voice clips 0.19 to 0.93 (10 of 12 at 0.5 or more), not-for-Voice clips 0.05 to 0.25, media alone –. A turn also needs its second answer, an open app, at 0.5 or more; it said "none" on every for-Voice clip but b02, n02.
- Jev's first answer to "said to Voice Layer?", laptop: for-Voice clips 0.14 to 0.92 (6 of 11 at 0.5 or more), not-for-Voice clips 0.05 to 0.10, media alone 0.15 to 0.15. A turn also needs its second answer, an open app, at 0.5 or more; it said "none" on every for-Voice clip but n02, q03.
- The app's speech recogniser (Parakeet TDT 0.6B v2), airpods: in the converse run it wrote the app's name for 2 of 6 named clips (q01, n02), as the first word for 2 (q01, n02); the name check needs it first.
- The app's speech recogniser (Parakeet TDT 0.6B v2), laptop: in the converse run it wrote the app's name for 1 of 6 named clips (q03), as the first word for 1 (q03); the name check needs it first.

## Recommended pair

His bar, from his Dec 5 answer: no clip missed, no turn held open by background media, no pause clip cut early. Each pair, against each line of it, per mic (laptop first: only it tests background media).

| Pair | Mic | Every scored clip found | No turn open at the end of the b03 30 s loop | No early cut on p01 to p04 | False turns | End delay median / max | Smart Turn calls | Its "no" answers | Ended by the 3 s fallback |
|---|---|---|---|---|---|---|---|---|---|
| smart-turn+silero @ 0.7 | laptop | yes (16/16) | yes (no turn) | yes | 0 (none) | 0.27 s / 0.38 s | 25 | 7 | 0 |
| smart-turn+silero @ 0.7 | airpods | yes (18/18) | yes (no turn) | **no** (p03, p04) | 0 (none) | 0.28 s / 0.35 s | 26 | 6 | 1 |
| smart-turn+ten @ 0.3 | laptop | yes (16/16) | **no** (1 turn(s), open 30.0 s, **never ended**) | **no** (p01) | 1 (b03) | 0.94 s / 3.75 s | 22 | 3 | 1 |
| smart-turn+ten @ 0.3 | airpods | yes (18/18) | yes (no turn) | yes | 2 (p04, x04) | 0.60 s / 1.17 s | 27 | 7 | 0 |

Laptop b01 and b02 are not scored (labels.json marks them `fixed`: his words could not be located under the media), so the laptop counts 16 speech clips and AirPods 18.
Both pairs run the same code over the same padded clips: Smart Turn v3.2 pinned at revision f766f81d3c, asked once per silence at 0.2 s, "finished" above 0.5, and 3 s of silence ends a turn anyway. Only the detector underneath differs: Silero at 0.7 on its 32 ms chunks, TEN at 0.3 on its 16 ms hops.
Early cuts outside the pause clips, not on his bar but counted in the tables above: smart-turn+silero @ 0.7 on airpods: x01.

**Recommendation.**
Neither pair meets the bar on both mics (smart-turn+silero @ 0.7 fails on airpods: early cuts on p03, p04; smart-turn+ten @ 0.3 fails on laptop: a turn still open at the end of the b03 loop, early cuts on p01). The nearer one is **smart-turn+silero @ 0.7**: it fails fewer lines of the bar (the rule: fewer failed bar lines, then fewer failing clips, then the shorter laptop median end).

TEN VAD's licence is Apache-2.0 with Agora's conditions: deploy it "solely for your benefit and the benefit of your direct End Users", and not to compete with Agora (README.md's options table has the quote); fine for this personal project.

## Wake fixes

His rule: a turn goes to Voice when it is said to Voice, and to the app he last named or focused. The Dec 4 runs had Brindle and Clock open and neither in front, so each fix is scored twice, once with each as the active app. On a named clip only the app it names is right; on an unnamed for-Voice clip any open app is right, since it names none. wake.py holds the rule and the scoring (test_wake.py freezes it); wakefix.py makes `raw/wake-fixes.jsonl`.

### B1: Jev's "said to Voice?" answer decides, and a turn that names no app goes to the active app

Recomputed from the Dec 4 Jev answers (`raw/shipped-jev.jsonl`), no new calls: a turn goes to Voice when Jev's first answer is 0.5 or more; to the app Jev names if it names one, else to the active app. Its segments are the shipped loudness line's, so a clip that line never turned into a segment (laptop p04, s01, s02; AirPods s01, s02) cannot wake under B1 here.

| Fix | Mic | Active app assumed | Right app on named (6) | Wrong app on named | Missed named | Wakes on unnamed for-Voice (8) | False wakes, not for Voice (4) | False wakes, no speech (2) |
|---|---|---|---|---|---|---|---|---|
| B1 | airpods | Brindle | 5 (q01, n01, n02, p01, b01) | 0 (none) | q03 | 5 (q02, n03, p02, p03, b02) | 0 (none) | 0 (none) |
| B1 | airpods | Clock | 1 (n02) | 4 (q01, n01, p01, b01) | q03 | 5 (q02, n03, p02, p03, b02) | 0 (none) | 0 (none) |
| B1 | laptop | Brindle | 2 (q01, n02) | 0 (none) | q03, n01, p01, b01 | 4 (q02, n03, p02, p03) | 0 (none) | 0 (none) |
| B1 | laptop | Clock | 1 (n02) | 1 (q01) | q03, n01, p01, b01 | 4 (q02, n03, p02, p03) | 0 (none) | 0 (none) |

### A: the recogniser given the open apps' names

Each recogniser ran once on each whole clip (not the loudness line's segments, which is where the Dec 4 booleans came from), given the names exactly as the configs spell them. "Name written first" is what the shipped name check needs; "name anywhere in a turn Jev scores 0.5 or more" asks whether B1's gate would make the first-word guard unneeded. A false name is the name written on a clip where he did not say that name first (x03 says Brindle mid-sentence).

| Recogniser | Mic | Name written first, named clips (6) | Name anywhere in a turn Jev scores 0.5 or more (6) | False names first | False names anywhere (of those, in a Jev-gated turn) | Speech clips with no words (18) | Speed (RTF) | Extra download |
|---|---|---|---|---|---|---|---|---|
| Plain Parakeet TDT 0.6B v2 (the app's recogniser), whole clips: the baseline | airpods | 2 (n01, n02) | 2 (n01, n02) | 0 (none) | 0 (none; gated: none) | 0 | 0.0112 | none |
| Plain Parakeet TDT 0.6B v2 (the app's recogniser), whole clips: the baseline | laptop | 4 (q01, q03, n01, n02) | 2 (q01, n02) | 0 (none) | 0 (none; gated: none) | 1 | 0.0135 | none |
| A1: Parakeet with FluidAudio's custom vocabulary (Brindle, Clock) | airpods | 3 (q01, n01, n02) | 3 (q01, n01, n02) | 0 (none) | 2 (p02, s02; gated: p02) | 0 | 0.0168 | 99 MB (FluidInference/parakeet-ctc-110m-coreml, the CTC encoder and tokenizer) |
| A1: Parakeet with FluidAudio's custom vocabulary (Brindle, Clock) | laptop | 4 (q01, q03, n01, n02) | 2 (q01, n02) | 0 (none) | 1 (p02; gated: p02) | 1 | 0.0196 | 99 MB (FluidInference/parakeet-ctc-110m-coreml, the CTC encoder and tokenizer) |
| Apple SpeechAnalyzer + SpeechTranscriber (the app's other engine), no names | airpods | 2 (n02, b01) | 2 (n02, b01) | 0 (none) | 0 (none; gated: none) | 0 | 0.0217 | none beyond the system's speech assets |
| Apple SpeechAnalyzer + SpeechTranscriber (the app's other engine), no names | laptop | 3 (q01, q03, n02) | 2 (q01, n02) | 0 (none) | 0 (none; gated: none) | 0 | 0.0248 | none beyond the system's speech assets |
| A2: Apple SpeechAnalyzer + SpeechTranscriber, names as contextual strings | airpods | 2 (n02, b01) | 2 (n02, b01) | 0 (none) | 0 (none; gated: none) | 0 | 0.0214 | none beyond the system's speech assets |
| A2: Apple SpeechAnalyzer + SpeechTranscriber, names as contextual strings | laptop | 3 (q01, q03, n02) | 2 (q01, n02) | 0 (none) | 0 (none; gated: none) | 0 | 0.0246 | none beyond the system's speech assets |
| A2 variant: Apple SpeechAnalyzer + DictationTranscriber, names as contextual strings | airpods | 0 (none) | 0 (none) | 0 (none) | 0 (none; gated: none) | 18 | 0.0584 | none beyond the system's speech assets |
| A2 variant: Apple SpeechAnalyzer + DictationTranscriber, names as contextual strings | laptop | 0 (none) | 0 (none) | 0 (none) | 0 (none; gated: none) | 18 | 0.0522 | none beyond the system's speech assets |

### The combined row: A1's transcript, a named app becomes the active one, B1 for the rest

A turn whose A1 transcript opens with an app's name goes to that app with no model call (the shipped name check); every other turn goes through B1.

| Fix | Mic | Active app assumed | Right app on named (6) | Wrong app on named | Missed named | Wakes on unnamed for-Voice (8) | False wakes, not for Voice (4) | False wakes, no speech (2) |
|---|---|---|---|---|---|---|---|---|
| A1 + B1 | airpods | Brindle | 5 (q01, n01, n02, p01, b01) | 0 (none) | q03 | 5 (q02, n03, p02, p03, b02) | 0 (none) | 0 (none) |
| A1 + B1 | airpods | Clock | 3 (q01, n01, n02) | 2 (p01, b01) | q03 | 5 (q02, n03, p02, p03, b02) | 0 (none) | 0 (none) |
| A1 + B1 | laptop | Brindle | 4 (q01, q03, n01, n02) | 0 (none) | p01, b01 | 4 (q02, n03, p02, p03) | 0 (none) | 0 (none) |
| A1 + B1 | laptop | Clock | 4 (q01, q03, n01, n02) | 0 (none) | p01, b01 | 4 (q02, n03, p02, p03) | 0 (none) | 0 (none) |

The same with plain Parakeet's whole-clip transcript (A0) in place of A1's, so the vocabulary's own share shows:

| Fix | Mic | Active app assumed | Right app on named (6) | Wrong app on named | Missed named | Wakes on unnamed for-Voice (8) | False wakes, not for Voice (4) | False wakes, no speech (2) |
|---|---|---|---|---|---|---|---|---|
| A0 + B1 | airpods | Brindle | 5 (q01, n01, n02, p01, b01) | 0 (none) | q03 | 5 (q02, n03, p02, p03, b02) | 0 (none) | 0 (none) |
| A0 + B1 | airpods | Clock | 2 (n01, n02) | 3 (q01, p01, b01) | q03 | 5 (q02, n03, p02, p03, b02) | 0 (none) | 0 (none) |
| A0 + B1 | laptop | Brindle | 4 (q01, q03, n01, n02) | 0 (none) | p01, b01 | 4 (q02, n03, p02, p03) | 0 (none) | 0 (none) |
| A0 + B1 | laptop | Clock | 4 (q01, q03, n01, n02) | 0 (none) | p01, b01 | 4 (q02, n03, p02, p03) | 0 (none) | 0 (none) |

### B2: Jev told which app is active

Run because B1 falls short on the laptop and its misses there are clips whose first answer was low. A scratch copy of the app's Jev request (never app/), sent twice per laptop speech clip with the whole-clip plain-Parakeet transcript as its text: once as the app sends it, once with a line naming the active app first. One attempt each.

| Request | Mic | Jev's first answer 0.5 or more: named (6) | unnamed for-Voice (8) | not for Voice (4) | Calls | Cost |
|---|---|---|---|---|---|---|
| as the app sends it | laptop | 3 (q01, n02, p01) | 4 (q02, n03, p02, p03) | 1 (x02) | 18 | $0.00034 (454 input tokens median) |
| with "Active app: Brindle." before it | laptop | 2 (q01, n02) | 4 (q02, n03, p02, p03) | 1 (x02) | 18 | $0.00035 (462 input tokens median) |

### What the wake fixes show

- B1 alone fixes most of the "none" problem: Jev's "none" no longer drops a turn that it scored as said to Voice.
  On AirPods it sends 5 of the 6 named clips to the right app when Brindle is active, but only 1 when Clock is, since four of them name Brindle and Jev named no app; on the laptop it sends 2 (Brindle active) or 1 (Clock active).
  It never wakes on a remark not meant for Voice or on media alone.
- Its laptop misses are mostly not decisions: three clips (p04, s01, s02) never became a segment under the shipped loudness line, and the rest (q03, n01, p01, b01, b02) got low first answers, 0.14 to 0.44.
- Whole clips change the recogniser's picture: plain Parakeet writes the name first on 4 of 6 laptop named clips and 2 of 6 AirPods ones, where the Dec 4 segments gave 1 and 2.
  So part of "the recogniser rarely writes Brindle" was the loudness line cutting or missing his turns, which a detector that finds every clip (both Smart Turn pairs above) removes.
- A1, FluidAudio's custom vocabulary, adds one named clip over plain Parakeet (AirPods q01) and rewrites one or two other clips' words into a name mid-sentence (never first, so the name check ignores them), for a 99 MB second model and about half again the recogniser's time.
- A2, Apple's SpeechTranscriber given the names, writes exactly what it writes without them, as Apple's documentation suggests: its contextual strings are documented for DictationTranscriber. DictationTranscriber itself, given the names, returned no words on any clip run from a file here (one attempt).
- The name check first and B1 for the rest (the combined rows) is the best on his clips: the laptop's right app on named clips goes from 1 (Dec 4) to 4 of 6 whichever app is active, with no false wake. With A1 it is 3 rather than 2 on AirPods when Clock is active; otherwise A0 and A1 give the same rows.
- B2, telling Jev which app is active, raised none of the low answers past 0.5 on his laptop clips and lost p01, so it gains nothing here.
- B1's zero false wakes on the laptop rest partly on the shipped loudness line: it never turned x02 or x04 into a segment, so Jev was never asked.
  Given x02's whole-clip transcript (B2's calls), Jev scored it 0.5 as the app sends it, exactly the threshold, and 0.68 with the active-app line; so once a detector hands B1 every clip, x02 would wake it falsely.

### Recommended default

**The name check first, then B1, with the recogniser the app already has (A0 + B1).**
A turn that opens with an app's name goes to that app, and that app becomes the active one; any other turn goes to Voice when Jev scores it as said to Voice, to the app Jev names, else to the active app.
It is the combined rule with nothing new to download: on his clips it matches A1 + B1 on every row but one AirPods clip, and B2 and A2 add nothing.
It leans on whole turns, which the new detector (Silero under Smart Turn, voice-turn-build) gives; under the shipped loudness line fewer names land.
A1 stays the next step if names still go unheard in use: one switch in FluidAudio, 99 MB, measured here.
Twelve named clips is a small sample: a one-clip difference between rows is within noise.
Its false wakes need checking on whole turns: x02, a laptop remark not meant for Voice, reaches Jev's threshold once it is a turn (above).

## Why the laptop log showed nothing

**Verdict (likely, unconfirmed on the laptop): the lines were there, but their text is redacted.**
Every Voice line reaches the unified log through `NSLog("%@", line)`, and macOS stores that argument as `<private>`.
So a search for the text ("Voice: wake", "Voice:") finds nothing even when the app logged plenty, and a search by process finds rows that read only `(Foundation) <private>`.
Whether his voice was heard cannot be told from the laptop's log as it stands; it can be told from voice-check, which is what the tables above do.
The bench answers that half: with the shipped -45 dBFS line, his quiet laptop clips do start and end turns, but a pause of 0.7 s or more cuts him off, and some clips never start a turn at all (the per-clip table above).
And with media playing in the room, the shipped line can start a turn that does not end until the media stops (b03, and its 30 s loop): a wake line is written only when a segment ends, so such a session writes none.

The evidence:

- The app's log hooks default to NSLog with the line as a `%@` argument: `Conversation.log` (app/Sources/VoiceCore/Conversation.swift:260), `AppTurns.log` (AppTurns.swift:53), `AppInstances.log` (AppInstances.swift:73) and `PlaceVoices.log` (PlaceVoices.swift:41). Nothing in app/Sources/Voice replaces them.
- The wake lines are written once per segment, and only when a segment ends: "wake dropped … (no words)" (Conversation.swift:497) and "wake named / not open / dropped" (Conversation.swift:519). A Level 2 name-mode session in which no segment ever starts writes no wake line.
- Such a session still writes lines with no speech at all: "active app … (start)" at launch and "active app … (front)" on every change of the front app (AppTurns.swift:110–118, called from VoiceApp.swift:354 and its didActivateApplication observer), plus "instance started …" for each open app with a config (AppInstances.swift:168). Two hours of use with Voice running would leave many rows.
- On the server (macOS 26.5.2), a test binary named Voice calling `NSLog("%@", "Voice: wake dropped 1.2s decided 0.40s")` and `NSLog("Voice: … \(x)")`: `log show --predicate 'process == "Voice"'` lists both as `Df Voice[…] (Foundation) <private>`; `--predicate 'eventMessage CONTAINS "Voice:"'` lists nothing; `--predicate 'subsystem == "com.revvu.Voice"'` lists nothing (NSLog lines have an empty subsystem and category). Both forms are redacted, and `--info --debug` changes nothing (NSLog writes at the Default level).
- Apple's `os_log(5)` man page: "Default level logging is enabled and persisted to disk", and `Enable-Private-Data` defaults to false, so private arguments are not captured unless a logging profile turns them on.
- In zsh, `log` is a shell builtin ("log: too many arguments"); `log show …` must be called as `/usr/bin/log`. A search typed as `log show` in zsh fails before it reaches the log.
- voice-check routes these same lines into its JSON output instead (app/Sources/voice-check/VoiceCheck.swift:410, 416, 426), so the server's log never holds them; the bench's raw lines are the per-clip record of whether a segment started.

To confirm on the laptop (agents never reach into it), over a window in which Voice was running:

```sh
/usr/bin/log show --last 3h --style compact --predicate 'process == "Voice"' | grep -c '<private>'
```

A count above zero confirms the verdict: the app logged, and the text was redacted.
Zero means Voice was not running in that window, or not under that process name.
To read the lines themselves, quit Voice and start it from Terminal, where NSLog also prints each line to stderr: `/path/to/Voice.app/Contents/MacOS/Voice 2>&1 | grep 'Voice:'`.
