# Voice experiments

Which small models, speech-to-text engines and ways of running them answer within a few seconds on Apple silicon.
The findings are in [RESULTS.md](RESULTS.md); the model picker reads [models.json](models.json).

## Inputs, fixed before any run

- `prompts.json`: 16 single everyday turns and 2 four-turn memory conversations.
- `system-prompt.txt`: the one system prompt every model gets; level 1 ships it.
- `judge-rubric.md`: how the blind judge scores a spoken reply.
- `audio/`: the rendered clips and `audio/clips.json` (text and true end of speech per clip); `render_audio.py` makes them with Paradee (Apache 2.0).

## Setup

Python with uv (versions pinned in `pyproject.toml` and `uv.lock`), Swift with the Command Line Tools only.
Run everything from this folder.

```sh
uv sync
swift build -c release --package-path swift/voicebench
swift build -c release --package-path swift/echospike
make -C swift/sttbench              # a signed .app: Apple's recognisers refuse a bare binary
```

## One command per bench

Each command below reruns a single turn or clip; drop `--only` (and `--runs`) for the full bench.
Single-turn reruns write to a scratch file, so `raw/` stays the record.

| Bench | Command |
|---|---|
| Apple Foundation Models | `swift/voicebench/.build/release/voicebench apple --runs 1 --only s01-greeting --out /tmp/apple.jsonl` |
| Open models on MLX | `uv run python bench_mlx.py --models Llama-3.2-1B-Instruct-4bit --runs 1 --only s01-greeting --tag rerun` (writes `raw/*-rerun.jsonl`; delete after) |
| Any OpenAI-compatible server | `swift/voicebench/.build/release/voicebench openai --base-url http://127.0.0.1:8080/v1 --model <id> --runtime mlx --runs 1 --only s01-greeting --out /tmp/x.jsonl` |
| Voice start and echo cancellation | `swift/echospike/.build/release/echospike --skip-voice-processing --out /tmp/voice.jsonl` (without the flag it tries voice processing, which waits on the microphone permission) |
| Speech to text | `swift/sttbench/.build/sttbench.app/Contents/MacOS/sttbench whisperkit --model openai_whisper-tiny.en --only s01-greeting-heart --out /tmp/stt.jsonl` (engines: `speechanalyzer`, `sfspeech`, `whisperkit`, `parakeet`) |
| End of speech | `swift/sttbench/.build/sttbench.app/Contents/MacOS/sttbench eos-silero --pad 2 --silence 0.5 --only p01-paused-heart --out /tmp/eos.jsonl` (also `eos-detector` and `eos-analyzer`, with `--pad 2`); `uv run python eos_energy.py --only p01-paused-heart --out /tmp/eos.jsonl` for the level-and-timer fallback |
| Blind judge | `uv run python judge.py --only s01-greeting --dry` (prints the batch; without `--dry` it calls a fresh Opus judge) |
| In-app runtimes | `swift build -c release --package-path swift/inapp-llama && swift/inapp-llama/.build/release/inapp-llama <model.gguf>`; `swift build -c release --package-path swift/inapp-mlx && cp .venv/lib/python3.12/site-packages/mlx/lib/mlx.metallib swift/inapp-mlx/.build/release/ && swift/inapp-mlx/.build/release/inapp-mlx` (the Command Line Tools cannot compile MLX's Metal shaders, so the binary borrows the Python wheel's) |
| Tables and models.json | `uv run python analyze.py` |
| One server, two conversations | `uv run python shared-server/run.py --repeats 1 --orders interleaved --out /tmp/shared` (a fresh server on a free port; `--out` keeps `shared-server/raw/` the record); `uv run python shared-server/run.py --summary` recomputes its README's figures |

## Layout

- `raw/`: one JSON line per request, clip or score; every figure in RESULTS.md is recomputed from it by `analyze.py`.
- `swift/<name>/`: the Swift programs, each its own package.
- `shared-server/`: whether one mlx_lm.server serves several conversations without a copy of the model each; its README holds the answer, its `raw/` the record.
- `hosted.json` and `hosted-research.md`: the researched hosted options (not measured), and the two Claude rows, Claude Opus and Claude Haiku (`runtime` `claude-code`).
  The Claude rows have no `base_url` and no key: they run the Claude Code signed in on the Mac, on that Claude plan, for your own use only, and beside an app they reach only Voice's `run_app`.
  Their `first_word_s` is measured (Dec 2, 2026, on the server, one Claude Code kept running: 0.98 s and 0.66 s); `quality` is null, since Claude was not rated on the models' talk scale.
  When Claude Code cannot answer, the app says "Install Claude Code", "Update Claude Code" or "Sign in to Claude Code".
  `start_model` names the model a fresh install of the app starts on, Claude Opus; `analyze.py` copies it into `models.json` beside `default_model`, which stays the pick among the models measured here and is what `voice-check` runs when no model is named.
- `recommend.py`, `recommended.json` and `test_recommend.py`: the tool score and the two recommendations `analyze.py` writes into `models.json`.
  `tool_score` on a model row has one meaning: the share right in the tool-call test (`toolcalls/`, arm A, 0 to 1), in Voice's turn for local models and Claude Code's turn for the Claude rows; null where the test did not run the model.
  `recommended` names the author's two picks, `conversation` (the same value as `default_model`) and `work` (a Claude row); the picker labels those rows, and nothing in the app sets the model from them.
  `recommended.json` holds his answer on which Claude: `work_model` is `haiku`, `opus`, or null for his default (the one right more often, Haiku on a tie); change it there and rerun `analyze.py`.
  Check with `uv run python -m unittest test_recommend`.
