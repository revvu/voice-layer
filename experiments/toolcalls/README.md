# Tool calls: can each model run the attached app's command?

Every model that makes sense for Voice today, tried on about thirty spoken requests through Voice's own turn, against the real date command and Brindle's real calendar command (on a scratch calendar).
The results are in [RESULTS.md](RESULTS.md); the rules, written before any model ran, are in [requests.json](requests.json): the requests, which calls count as right, what the answer must say, the three arms and the default-pick rule.

## Why the turn is Voice's own

Each request is a spoken audio file played into `voice-check`, Voice's test runner, which runs the app's real turn: speech to text, the model with `run_app` offered, the command, its output back to the model, the spoken answer.
No evaluation library (Inspect AI, promptfoo, the Berkeley Function Calling Leaderboard) is used, because matching Voice's exact turn is the point; the scripts here only drive `voice-check`, keep the calendar scratch, and label what came back.
Claude and Apple's own turn are labelled samples of their own turns, not Voice's: Voice had no Claude path when they ran, and its Apple model ignores the tool.
The two Codex rows ran later through Voice's own turn: `voice-check` with an agent-link Codex row, so Codex runs the app's command through Voice's tool server.

## The calendar command is not published

`brindle-cal` is the calendar tool of the author's own app, shown here under a made-up name, as is the app.
Its source is not public, so the calendar turns and the wrapper tests that need it cannot be run again; the recorded runs and results stand.
The names in the recorded transcripts were changed to match.

With a calendar command of your own, `BRINDLE_CAL` names an adapter for it that reads and writes only the file `BRINDLE_STORE` names.
The wrapper refuses, without running it, a program that never mentions `BRINDLE_STORE`: the author's command reads a variable of its own name, and run directly it would open the real calendar.

## Setup (on the Mac that runs it)

```sh
make -C ../app app                                          # app/.build/Voice.app with voice-check
export BRINDLE_CAL=/path/to/brindle-cal-adapter              # see above
uv sync                                                     # from experiments/
```

`run.py` points the build's bundled `models.json` (never the committed one) at a port of its own, so it never touches a model server already on 8080, and starts `mlx_lm.server` for each model with `HF_HUB_OFFLINE=1`.

## Which Voice these results measured

Every voice-check turn here ran on Voice at 46583f5, built before the run started on Dec 2.
While it ran, main gained five commits (b3ec4f3, e4c8025, 80be25f, 8797a0e, 7b1c898; main at 9d8ced1):
Voice now splits a call whose arguments are one spaced string, as arm C's wrapper does, so arm C measured what Voice ships from 9d8ced1 on;
and its config loader takes only `version`, `name`, `command` and `about`, so the `model` and `confirm` fields `run.py` wrote then had to be dropped before rerunning on a newer build.

The Codex rows ran on Dec 22, 2026, on the Voice that added them, where the config is version 2 (one tool, `date` or `brindle-cal`, with the same command and about text), and `run.py` writes it that way now.
An agent-link row's command is a small script in `.scratch/` that sets `BRINDLE_STORE` and `BRINDLE_CAL` and runs the real one, because agentlinkd, not `voice-check`, starts the agent and its tool server, so `voice-check`'s environment never reaches the command.

## One command per part (from experiments/)

| Part | Command |
|---|---|
| Wrapper tests | `uv run --with pytest pytest toolcalls/test_wrappers.py` |
| One model, arm A (Voice as it ships) | `uv run python toolcalls/run.py --model mlx-community/gemma-4-e4b-it-4bit --arm A` |
| Arm B (one sentence added to the about text) or C (the split wrapper) | the same with `--arm B` or `--arm C` |
| Several models in a row | `sh toolcalls/run_models.sh A <model-id>...` |
| A new candidate (not in models.json) | add `--extra-row '{"id": "<model-id>", "name": "<name>"}'` |
| The repeat check (first five requests twice) | `uv run python toolcalls/run.py --model mlx-community/gemma-4-e4b-it-4bit --only d01-weekday d02-time d03-date d04-day-and-time d05-year --tries 2 --tag repeat`, then rename the file to `raw/repeat-gemma-4-e4b-it-4bit.jsonl` |
| Apple as Voice ships it (ignores the tool) | `uv run python toolcalls/run.py --model apple-foundation --arm A --no-server` |
| Apple's own turn, with the tool wired up | `swift build -c release --package-path toolcalls/apple && uv run python toolcalls/apple/run_apple.py` |
| Claude Code's turn (Haiku, Sonnet, Opus) | `uv run python toolcalls/claude/run_claude.py --model haiku` |
| A Codex row through agent-link | `AGENT_LINK_HOME=<scratch folder> uv run python toolcalls/run.py --model agent-link/codex/gpt-6-luna --arm A --no-server`, with `agentlinkd` started on the same `AGENT_LINK_HOME` |
| RESULTS.md from raw/ | `uv run python toolcalls/analyze.py` |

Rerunning a part appends to its raw file; delete the file first for a clean rerun.

## Files

- `requests.json`: the requests, the checks, the fixture calendar, arm B's sentence and the pick rule. Never edited after the first raw result; a fix goes in `requests-v2.json`.
- `apps/`: the `voice-layer.json` each arm ran with (written by `run.py`; `command` holds this Mac's absolute paths).
- `brindle_cal.py`: runs the real `brindle-cal` only on `BRINDLE_STORE`, refusing without it or on the real calendar.
- `split_args.py`: arm C's wrapper; a single spaced argument is split with `shlex.split`, every other call passes unchanged.
- `run.py`, `run_models.sh`: drive `voice-check`; a logging proxy keeps each model pass, so calls Voice could not read and calls written as text are counted.
- `claude/`: the MCP server offering only `run_app` (official MCP Python SDK) and the `claude -p` runner.
- `apple/`: Apple's own turn (FoundationModels `Tool` with a hand-built `GenerationSchema`) and its runner.
- `analyze.py`: labels every turn and call by `requests.json` and writes `RESULTS.md` and `raw/labels.jsonl`.
- `gaps.json`: each model or part not run, with its reason. `names.json`: display names.
- `raw/`: one JSON line per turn: the `voice-check` line, the proxy's passes, the calendar after the turn.
- `audio/`: each request spoken by Paradee's `af_heart` voice, as `../render_audio.py` renders clips.
