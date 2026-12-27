# Wake by name: the clip run

Evidence for his try on the laptop, not a pass bar.
Recorded speech was pushed hands-free into the same listening path the microphone feeds, at level 2 with the wake mode on; synthetic voices in a silent "room" are a floor, and a real room is his to judge.

The published numbers come from earlier recordings in macOS's own voices, which cannot be shared; the committed clips are Paradee's, so a rerun will not match them exactly.

## What it found

| Measure | Result |
|---|---|
| Missed wakes (addressed clips that were not a turn) | **0 of 10** |
| False wakes (other clips that became a turn) | **0 of 20** (10 with "Kestrel" mid-sentence or no name, 10 of chatter in a second voice) |
| End of turn after the true end of speech | median 0.693 s, min 0.622 s, max 0.722 s, all 30 clips; no early ends |
| Wake decision after the detected end of speech (writing down + name check) | median 0.070 s, min 0.070 s, max 0.150 s |
| First spoken word after the true end, named turns | median 2.365 s, min 1.994 s, max 2.699 s; every named turn ran the app's tool once |
| Dropped clips: model calls, states shown other than listening, `transcript` fields | 0, 0, 0 |

The name was written down right on every addressed clip, and none of the 20 others opened with it, including "Did you see the kestrel over the field" and "I told Kestrel's team", where it is mid-sentence.
Wake mode adds no time to a named turn beyond level 2's own: the decision is the speech to text level 2 already ran, then a word compare.

## Run

- 30 clips from `render_clips.py` (`audio/clips.json`): 10 addressed ("Kestrel, add milk and eggs.", Samantha), 10 not addressed (Samantha), 10 chatter (Daniel), interleaved addressed, not addressed, chatter.
- `run.sh`: `voice-check --converse … --level 2 --wake name --apps-folder DIR --running com.example.kestrel --model claude-haiku-5-5`, where `DIR/com.example.kestrel.json` is `app/samples/list/voice-layer.json` named "Kestrel".
- Speech to text `parakeet-tdt-0.6b-v2`; pause 0.7 s; tail 0.2 s; on the server, 3 Dec 2026, at commit a43000b (this branch merged with main at d881d6b).
- Raw lines: [raw/run.jsonl](raw/run.jsonl), one per clip plus a `wake` line per decision; `python3 wake/analyze.py wake/raw/run.jsonl` (from `experiments/`) prints the table.
- A grep of the run's whole log, its raw lines and its Claude Code session folders for three chatter clips' rare words (zeppelin, marmalade, trombone) finds none.

An earlier run of the same clips on the same commit hung once: a named turn's reply (a07) started speaking and never finished, so the run waited forever at its seventh named turn.
Claude Code had finished the reply; the voice never reported its last sentence played.
The rerun above did not repeat it, and nothing in the wake mode touches the voice; it is noted here in case his laptop shows a reply that never ends.

## What this cannot show

- His voice, a real room's noise, music, or other people talking near the microphone: the quiet timer is loudness alone, so noise can hold a turn open.
- Whether opening every sentence with a name feels natural, which is the question the prototype exists to answer.
- A held removal can't be confirmed in this mode: "Kestrel, remove the eggs" (a04) was held for his yes, but his next turn must open with the name too, and "Kestrel, yes" is not a plain yes, so the removal is never run.

# Jev decides, with no name: the clip run

The jev setting (`wakeMode jev`) on the same clips plus 12 said to an app with no name, calling Jev live with his TypeSafe key.
Evidence for his try, not a pass bar; the same floor applies: synthetic voices in a silent room.

## What it found, beside the name setting

| Measure | Name setting (above) | Jev setting |
|---|---|---|
| Missed wakes, named clips ("Kestrel, add milk and eggs.") | 0 of 10 | **0 of 10** |
| Missed wakes, unnamed clips ("Add milk to my shopping list.", "What day of the week is it?") | 10 of 10 would be dropped: no name (not run) | **0 of 12** |
| False wakes (name mid-sentence or absent, and chatter) | 0 of 20 | **0 of 20** |
| Wrong app (a turn in the other open app) | n/a, one app open | **0 of 22** (8 unnamed for Kestrel, 4 for Heron) |
| Jev's round trip | n/a | median 0.055 s, min 0.030 s, max 0.201 s (42 calls, all HTTP 200) |
| Wake decision after the detected end of speech (writing down + decision) | median 0.070 s, max 0.150 s | median 0.190 s, min 0.130 s, max 0.380 s |
| End of turn after the true end of speech | median 0.693 s | median 0.677 s, max 0.726 s; no early ends |
| First spoken word after the true end, turns | median 2.365 s, max 2.699 s | median 2.042 s, min 1.502 s, max 2.999 s (22 turns) |
| Dropped clips: model calls, states shown other than listening, `transcript` fields | 0, 0, 0 | 0, 0, 0 |
| Tokens per call | n/a | input median 455 (max 459), output median 66 |
| Cost | none | input $0.0138 an hour of room talk; **$0.83 a month** at two hours a day; output not priced |

Jev adds about 0.12 s to each decision over the name check: its median round trip is 0.055 s, and the rest is the network and the request around it.
The first word came sooner than in the name run, by chance of the replies (Claude Code's answer time varies more than Jev's), not because of Jev.

Cost: one call per segment, a segment every 5 s of room talk (720 calls an hour), at the measured mean of 456 input tokens a call and TypeSafe's $42 per billion input tokens (typesafe.ai, 3 Dec 2026) is $0.0138 an hour, $0.83 a month at 60 hours.
Output, 66 tokens a call (47,000 an hour), has no published price; at the input price it would add $0.12 a month, to $0.95.
The input is more than twice prep's estimate of 200 tokens: each call carries both questions and every open app's description (here two apps, 166 and 143 characters), so each extra open app with a config adds tokens.

Seven of the 22 turns answered without running the app's tool (for example "Eggs are already on your list"), from that app's own conversation; that is the reply model's choice and the same in either setting.
One Heron turn ("What time is it right now?") ran `date` with a format it rejected; that too is the reply model's, not Jev's.

## The decision

- State: the segment's text only.
- Question a, a yes-or-no question (noul): "Is this a request to a voice assistant, asking it to act or answer now?"
- Question b, a choice: "Which app is this said to, to have it do something?", one option per open app with a config (its bundle identifier; described by its config name and its tools' about lines, cut to 300 characters), plus `none`: "None of these apps: not said to an app, or none of them can do it".
- A turn when a is at least 0.5 and b's chosen app is not `none` with probability at least 0.5 (`jevThreshold`, default 0.5).
- Model: `jev-latest`, which resolved to `jev-1.14.0` on every call.

The wording was tuned on these clips' texts (sent as text, not through speech to text) before the run: prep's question a ("Is this said to a voice assistant to have an app do something, rather than to another person, to the room, or thinking aloud?") gave the addressed clips only 0.42 to 0.88, so at 0.5 three were missed, and at 0.4 one was a false wake ("We should add milk to the list later.", 0.43 with Kestrel).
The shorter question above lifted every addressed clip to 0.51 or more and kept every other clip at 0.6 or less on question a, and the choice put every other clip on `none` or on a low question a; the two answers cover each other's mistakes ("Can you pass me the remote?" is 0.55 on question a, but `none` on question b).
Tuning on the same clips that measure it flatters the result: his own phrasing in a real room is the test.

## Run

- 42 clips: the 30 above in the same order, then u01 to u12 (`render_clips.py`, group `unnamed`, Samantha).
- `WAKE=jev experiments/wake/run.sh DIR CLAUDE_DIR`: `voice-check --converse … --level 2 --wake jev --apps-folder DIR --running com.example.kestrel --running com.example.heron --model claude-haiku-5-5`, where DIR holds Kestrel (`app/samples/list`) and Heron (`app/samples/clock`, date and cal).
- On the server, 3 Dec 2026, at commit f2b709f; speech to text `parakeet-tdt-0.6b-v2`, pause 0.7 s, tail 0.2 s.
- The key: voice-check's own Keychain read waits on a prompt to allow it, which nobody can answer on the server, so `run.sh` reads the item with `security` and hands it to voice-check in `TYPESAFE_API_KEY`; it is never written to a file or printed. The app reads the Keychain itself, which may ask once on his laptop.
- Raw lines: [raw/run-jev.jsonl](raw/run-jev.jsonl), one per clip with its `jev_line` (both probabilities, the chosen app, the status, the round trip, the tokens, the version; never the words), plus a `wake` line per decision; `python3 wake/analyze.py wake/raw/run-jev.jsonl` prints the table. A Core ML warning that the speech to text printed to standard output was cut from the front of the first line.
- A grep of the raw lines, the run's error log and its Claude Code session folders for three chatter clips' rare words (zeppelin, marmalade, trombone) finds none: dropped segments are not kept on the Mac. Their text did go to TypeSafe, as every segment's does in this setting.

## What this cannot show

- Whether Jev holds up on his phrasing, half-sentences, or speech meant for a person but phrased as a command ("add some salt"); the clips are short, clean and tuned on.
- Speech in the room that is about an app's subject but not for it ("we should add milk to the list later" was dropped here, at 0.23).
- How it feels to talk with no name, which is the question this prototype exists to answer.
