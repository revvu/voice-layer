# Results

Measured on the server, an Apple M1 Pro MacBook Pro with 16 GB and its lid closed, macOS 26.5.2, Swift 6.3.3 with the Command Line Tools only, on 2026-11-27.
Every number in the tables below is recomputed from `raw/` by `analyze.py`; the prose around them is by hand.

**The voice's start on the shipped path is not slower than `speak`:** a warm `AVSpeechSynthesizer.write` hands its first buffer to the `AVAudioPlayerNode` in about 0.02 s, so level 1 can build on that graph.

## What was measured, and what was not

- **Measured:** Apple Foundation Models and ten open models (0.8B to 8B, 4-bit) on MLX through `mlx_lm.server`; the voice's start; speech to text (SpeechAnalyzer, WhisperKit at four sizes, Parakeet); end of speech (four methods); three in-app runtime builds.
- **Not run, by choice: Ollama, llama.cpp's `llama-server` and the three-runtime head to head.** Installing them (`brew install ollama llama.cpp`, and the official release archives as a fallback) was refused by the agent's permission check on the server, and MLX was then settled on (Nov 27, the recommended default on the run's stop; not the author's own choice), since the app will run its model in-process and MLX is the fastest in-process runtime found. So every open model ran on MLX only. The closest evidence is the in-process spikes below (Llama 3.2 1B: about 131 tokens/s with llama.cpp, 184 with mlx-swift-lm, 167 through `mlx_lm.server`). No Ollama tags were pulled; none are running.
- **Not measured: hosted models.** No working key exists (OpenRouter spend: $0). The hosted section is research from published figures.
- **Speech is synthetic.** The published numbers come from earlier recordings in macOS's own voices, which cannot be shared; the committed clips are Paradee's, so a rerun will not match them exactly. A real voice on a real microphone is the real test, so word error here is a floor.
- **The server is shared.** Other jobs used the CPU at the same time; the GPU-bound model timings are the least affected, but expect a little noise.

<!-- tables:start (written by analyze.py) -->
### The model table (warm medians over the 16 single turns, 3 runs each)

First word = first sentence + the voice's warm start on the shipped path (0.021 s). Whole wait = default speech to text (0.07 s) + first word. Tool score = the share of the tool-call test's requests the model got right in Voice as it ships (the Right share for arm A in [toolcalls/RESULTS.md](toolcalls/RESULTS.md)).

| Model | Runtime | Licence | First token s | First sentence s | **First word s** | 90th pct first word s | Cold first word s | Whole wait s | Tokens/s | Reply tokens | Quality (1–5) | Tool score | Load s | Peak GB | Download GB |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Llama 3.2 1B | mlx | Llama 3.2 Community License | 0.04 | 0.14 | **0.16** | 0.25 | 0.21 | 0.23 | 167 | 68 | 2.9 | 1/30 (3%) | 0.7 | 0.9 | 0.71 |
| Qwen 3.5 2B | mlx | Apache-2.0 | 0.07 | 0.15 | **0.17** | 0.35 | 0.35 | 0.24 | 96 | 60 | 2.6 | 11/30 (37%) | 1.3 | 1.3 | 1.75 |
| Gemma 4 E2B | mlx | Gemma Terms of Use | 0.05 | 0.18 | **0.20** | 0.30 | 0.53 | 0.27 | 67 | 29 | 4.1 | 13/30 (43%) | 2.3 | 2.8 | 3.58 |
| Qwen 3.5 0.8B | mlx | Apache-2.0 | 0.05 | 0.20 | **0.22** | 0.34 | 0.57 | 0.29 | 138 | 51 | 1.9 | 13/30 (43%) | 1.2 | 0.7 | 0.65 |
| Phi-4-mini | mlx | MIT | 0.09 | 0.37 | **0.39** | 0.58 | 0.47 | 0.46 | 60 | 42 | 3.4 | 11/30 (37%) | 1.0 | 2.4 | 2.18 |
| Gemma 4 E4B | mlx | Gemma Terms of Use | 0.10 | 0.39 | **0.41** | 0.57 | 0.78 | 0.48 | 42 | 29 | 4.3 | 18/30 (60%) | 3.5 | 4.5 | 5.18 |
| SmolLM3 3B | mlx | Apache-2.0 | 0.13 | 0.43 | **0.45** | 0.62 | 0.80 | 0.52 | 65 | 40 | 3.8 | 12/30 (40%) | 0.9 | 2.2 | 1.75 |
| Qwen 3.5 4B | mlx | Apache-2.0 | 0.15 | 0.48 | **0.50** | 0.65 | 0.81 | 0.57 | 52 | 46 | 3.8 | 14/30 (47%) | 1.7 | 2.8 | 3.06 |
| Llama 3.2 3B | mlx | Llama 3.2 Community License | 0.08 | 0.53 | **0.55** | 0.76 | 0.52 | 0.62 | 72 | 48 | 4.0 | 1/30 (3%) | 0.9 | 2.1 | 1.82 |
| Apple Foundation Models | apple | Apple macOS licence | 0.56 | 0.75 | **0.77** | 1.15 | 1.30 | 0.84 | 58 | 49 | 3.8 | 11/30 (37%) | – | – | 0.00 |
| Llama 3.1 8B | mlx | Llama 3.1 Community License | 0.17 | 0.98 | **1.00** | 1.41 | 1.69 | 1.07 | 36 | 45 | 4.0 | 0/30 (0%) | 1.5 | 4.8 | 4.53 |

Judge: 264 replies scored (run 1, one turn per batch). Second judge on 20 random replies: 19/20 within one point, 15/20 exact.

### The default pick

Rule applied: lowest warm first word among models scoring at least 3.5.

**Default model: Gemma 4 E2B** (mlx-community/gemma-4-e2b-it-4bit), quality 4.1: 0.07 s speech to text + 0.18 s first sentence + 0.021 s voice = **0.27 s**.

Fastest (the picker's quick end): Llama 3.2 1B, first word 0.16 s, quality 2.9.  
Best within a 3 s whole wait (the picker's quality end): Gemma 4 E4B, quality 4.3, whole wait 0.48 s.

**Default speech to text: parakeet-tdt-0.6b-v2**, the lowest-latency engine with word error under 10%: 8.1% word error, 0.07 s after the audio ends.

### The two recommendations

Both are the author's picks (Dec 2, 2026): Gemma for conversation, just talking, and Claude for work, running an app's tool. The picker labels the two rows; he still chooses one model, and nothing in Voice sets the model from a recommendation.

**Recommended for conversation: Gemma 4 E2B** (mlx-community/gemma-4-e2b-it-4bit), the default pick above: quality 4.1, first word 0.20 s, tool score 13/30 (43%).

**Recommended for work (app tools): Claude Opus (direct)** (claude-opus-5-5), tool score 28/30 (93%), first word 0.98 s. The author's answer decided between Haiku and Opus: "Opus as the work recommendation" (the author, Dec 2, 2026, having seen the final tool-call results and the measured first-word times).

The Claude rows' tool scores are Claude Code's turn: the same 30 requests and checks, with Claude Code and the app's one tool around the model in place of Voice's own turn.

| Claude row | Tool score (Claude Code's turn) | First word s |
|---|---|---|
| Claude Opus (direct) | 28/30 (93%) | 0.98 |
| Claude Haiku (direct) | 21/30 (70%) | 0.66 |

The Codex rows run through agent-link on the ChatGPT plan, and their tool scores are Voice's own turn (voice-check), the same 30 requests and checks. Their first word is the median of ten plain spoken turns through voice-check.

| Codex row | Tool score (Voice's turn) | First word s |
|---|---|---|
| GPT-6.3-Astra (Codex) | 24/30 (80%) | 2.42 |
| GPT-6-Luna (Codex) | 13/30 (43%) | 1.15 |

### Speech to text (Samantha and Daniel, 16 turns + 4 hard lines each)

| Engine | Model | Clips | Word error | Word error, hard lines | Latency s (median) | First partial s | Load s | On frontier | How it was fed |
|---|---|---|---|---|---|---|---|---|---|
| parakeet | parakeet-tdt-0.6b-v2 | 40 | 8.1% | 28.1% | 0.07 | – | 0.3 | yes | whole clip after the audio ends; warm |
| whisperkit | openai_whisper-tiny.en | 40 | 13.8% | 45.8% | 0.07 | – | 1.1 |  | whole clip after the audio ends; warm |
| speechanalyzer | – | 40 | 12.6% | 42.7% | 0.09 | 3.95 | – |  | real time, 100 ms chunks; latency = end of audio to last final result after finalizeAndFinishThroughEndOfInput |
| whisperkit | openai_whisper-base.en | 40 | 10.6% | 36.5% | 0.10 | – | 17.0 |  | whole clip after the audio ends; warm |
| whisperkit | openai_whisper-small.en | 40 | 8.1% | 27.1% | 0.31 | – | 87.9 |  | whole clip after the audio ends; warm |
| whisperkit | openai_whisper-large-v3-v20240930_turbo | 40 | 9.4% | 33.3% | 0.74 | – | 234.0 |  | whole clip after the audio ends; warm |
| sfspeech | – | 0 | – | – | – | – | – | – | failed: `hung: SFSpeechRecognizer.requestAuthorization never returned in a headless app (the speech-recognition permission prompt has nobody to answer it); the bench kil` |

### End of speech (delay after the true end; false ends on the 10 paused clips)

| Method | Setting | Median delay s | Max delay s | Missed | False ends (paused clips) | False ends (normal clips) |
|---|---|---|---|---|---|---|
| energy-timer | 0.5 s silence, -45 dBFS, 32 ms frames | 0.51 | 0.54 | 0/40 | 6/10 | 0/40 |
| energy-timer | 0.7 s silence, -45 dBFS, 32 ms frames | 0.70 | 0.73 | 0/40 | 0/10 | 0/40 |
| energy-timer | 1.0 s silence, -45 dBFS, 32 ms frames | 1.02 | 1.05 | 0/40 | 0/10 | 0/40 |
| silero-fluidaudio | VadSegmentationConfig.default, 256 ms chunks | 1.14 | 1.32 | 0/40 | 0/10 | 0/40 |
| speechanalyzer-final | volatile results, no finalize call | 1.62 | 3.06 | 13/40 | 0/10 | 0/40 |
| speechdetector | sensitivity medium | – | – | 40/40 | 0/10 | 0/40 |
| silero-fluidaudio | minSilenceDuration 0.3 s, otherwise default, 256 ms chunks | 0.88 | 1.06 | 0/40 | 0/10 | 0/40 |
| silero-fluidaudio | minSilenceDuration 0.5 s, otherwise default, 256 ms chunks | 0.88 | 1.06 | 0/40 | 0/10 | 0/40 |

### The voice's start

Warm `AVSpeechSynthesizer.write` → `AVAudioPlayerNode` start (first buffer scheduled): median **0.021 s** over the 16 first sentences.  
Warm `speak` → `didStart` delegate: median 0.0011 s; that callback fires before audio is heard, so it is not comparable.

<!-- tables:end -->

## Reading the model table

- **First word** is what he would feel after speech to text: the request to the end of the model's first complete sentence (NaturalLanguage's `NLTokenizer`, unit `.sentence`, on the streamed text), plus the voice's warm start. The app speaks sentence by sentence, so the rest of the reply does not count.
- **Warm** is the median over the 16 single turns × 3 runs (47 replies: the first request of each process is the cold one), each after the server or session has answered once; **cold** is the first request of a fresh process (for MLX, a fresh `mlx_lm.server` after its model loaded).
- **Quality** is the blind judge's mean over run 1's 24 turns (16 single turns and the 8 conversation turns), 1 to 5, under `judge-rubric.md`.
- **Apple Foundation Models** is quick in the median but stalls: a few turns took 6 to 7 s before any text (see the 90th percentile column). Its `tokens_per_s` is reply tokens over streamed snapshots that arrive in bursts, so it overstates the decode rate.
- Thinking was off for every model (`chat_template_kwargs: {"enable_thinking": false}`); no reply leaked thinking text.
- Peak memory is MLX's own peak over a load and one 120-token reply. No model came near 8 GB; Llama 3.1 8B peaked highest.

## Hosted options (researched, not measured)

Full table, arithmetic and sources with dates: [hosted-research.md](hosted-research.md).
Every figure is researched from published pages on 2026-11-27, not measured; no account was created and no hosted API was called. **OpenRouter spend: $0** (no working key appeared in Doppler during the run).
Estimated cost a month assumes 30 minutes of talk a day: 2,700 requests, 1.809M input and 0.162M output tokens.

| Option | Model | Price in / out per 1M tokens | Free-tier limits | Published speed (source, date) | Est. $/month |
|---|---|---|---|---|---|
| Groq free plan | `openai/gpt-oss-20b` | $0.075 / $0.30 | 30 req/min, 1,000/day, 200K tokens/day: covers 30 min a day | 883 tok/s, 0.18 s to first token (Artificial Analysis, read 2026-11-27) | $0 free; $0.18 paid |
| OpenRouter | `meta-llama/llama-3.1-8b-instruct` | $0.05 / $0.08 | Paid; `:free` models need a one-time 10-credit purchase for 1,000/day | 632 tok/s, 0.20 s (Groq endpoint; Artificial Analysis, read 2026-11-27) | $0.10 |
| OpenRouter | `mistralai/mistral-nemo` | $0.029 / $0.03 | Paid | unknown (no Artificial Analysis page) | $0.06 |
| Cerebras | `gpt-oss-120b` | $0.35 / $0.75 | No lasting free tier: $5 trial credit for 30 days | 1,817 tok/s, first answer 1.8 s (Artificial Analysis, read 2026-11-27) | $0.76 |
| Google Gemini | `gemini-2.5-flash-lite` | $0.10 / $0.40 | Free of charge; limits no longer published | first-token figures of 12 to 20 s look anomalous (Artificial Analysis, read 2026-11-27) | $0 free; $0.25 paid |

Links: [Groq rate limits](https://console.groq.com/docs/rate-limits), [Groq models](https://console.groq.com/docs/models), [OpenRouter limits](https://openrouter.ai/docs/api-reference/limits), [OpenRouter models API](https://openrouter.ai/api/v1/models), [Cerebras rate limits](https://inference-docs.cerebras.ai/support/rate-limits), [Gemini pricing](https://ai.google.dev/gemini-api/docs/pricing), [Artificial Analysis gpt-oss-20b providers](https://artificialanalysis.ai/models/gpt-oss-20b/providers).
These five enter `models.json` as hosted rows with working OpenAI-compatible base URLs, so they work once a key is pasted; their timing and quality fields are null.

## Spikes

### End of speech (level 2)

Each clip was fed with 3 s of silence after speech (`--pad 2` on top of the clip's own 1 s; an unpadded first pass cut the 1 s timers off at the clip's end, kept as `out/eos-unpadded.jsonl` in the run's evidence, not in `raw/`).
The 10 paused clips stop for 0.4 to 0.6 s mid-sentence; ending the turn there is a false end. The table above has every figure.
SpeechAnalyzer and SpeechDetector were fed in real time; the level timer and Silero were timed on the audio clock (the moment the deciding chunk ends), so their delays leave out their own compute, a few milliseconds per 256 ms chunk for Silero (not measured separately).

- **Level and silence timer, 0.5 s:** ends 0.51 s after he stops, but cut 6 of the 10 paused clips mid-sentence. Too eager.
- **Level and silence timer, 0.7 s:** 0.70 s, no false ends, nothing missed. The best measured, but on digital silence; a real room's noise may sit above a fixed level, so on his laptop it could wait too long or need a tuned threshold (reasoned, not measured: every clip here ends in digital silence).
- **Level and silence timer, 1.0 s:** 1.02 s, no false ends: safe and slow.
- **Silero VAD (FluidAudio), default settings (0.75 s minimum silence):** 1.14 s, no false ends, nothing missed. It judges voice, not loudness, so room noise should not hold the turn open (reasoned, not measured here).
- **Silero VAD, minimum silence 0.5 s or 0.3 s:** both 0.88 s (max 1.06 s), still no false ends on the 0.4 to 0.6 s pauses. Below 0.5 s the setting stops mattering: Silero's own hysteresis and its 256 ms chunks set the floor.
- **SpeechAnalyzer's last result turning final:** 1.62 s median, up to 3.06 s, and missed 13 of 40 within 3 s. Not a turn signal.
- **Apple's SpeechDetector:** reported no result at all on any clip, padded or not, beside a SpeechTranscriber on macOS 26.5.2. Unusable as wired here; the cause is unknown.

**Recommendation for level 2: Silero VAD with a 0.5 s minimum silence, measured at 0.88 s after he stops, with no false ends.**
It is 0.18 s slower than the 0.7 s level timer on these clean clips, and buys robustness to room noise, which a fixed level does not have; the 0.5 s level timer shows what a shorter, loudness-only rule does to his mid-sentence pauses.
The whole wait he feels at level 2 is therefore about 0.88 s of end of speech plus the 0.27 s whole wait of the default pick above (0.07 s speech to text + 0.18 s first sentence + 0.021 s voice), about 1.15 s, on synthetic speech.
This matches Pipecat's default stop of about 0.8 s, below.

### Why the turn-taking pipeline is our own

The mature voice-agent pipelines, Pipecat (Python) and LiveKit Agents (Python or Node.js), are frameworks built around a server and a transport (WebRTC or WebSocket) to a client; his brief asks for a native SwiftUI app with speech in and out on the device, so wrapping either would add a Python process and a network hop between the microphone and the voice for no gain.
The turn-taking is therefore ours, and small: voice activity detection, an end-of-turn rule, and cancelling the voice when he starts talking.
What is borrowed from them: Pipecat's VAD defaults (speech starts after about 0.2 s of voice, stops after about 0.8 s of silence at confidence 0.7) as the starting thresholds; Silero VAD, the detector both frameworks ship; Pipecat's smart-turn idea (a small model that judges whether a pause ends the turn) as the upgrade path if a silence timer cuts him off mid-thought; and both frameworks' interruption rule, that new speech from the user stops the bot's audio at once and drops the queued sentences (level 3).

### Echo cancellation (level 3)

- **Builds:** yes. `swift/echospike` builds with the Command Line Tools and runs the shipped speech path (`AVSpeechSynthesizer.write` into an `AVAudioPlayerNode` on one `AVAudioEngine`).
- **Input device present:** one, "MacBook Pro Microphone" (`raw/voice-start.jsonl`, check `input_devices`); the server's lid is closed, so it hears nothing useful.
- **Enables: unknown on the server.** `inputNode.setVoiceProcessingEnabled(true)` (Apple's echo cancellation) waits on the microphone permission prompt (authorization status 0, not determined), which nobody can answer on a headless server; the call hung and was killed after 60 s (`out/echospike-voice-processing.log`). Even touching `inputNode` triggers the prompt, so the timing runs use `--skip-voice-processing`.
- **What level 3 should assume:** the app asks for the microphone once, then turns voice processing on for the input node before starting the engine; the player node on the same engine is the reference signal it cancels. Whether it removes the Mac's own voice well enough to let him interrupt is unknown until it runs on his laptop with its speakers and microphone.

### In-app runtimes (level 1)

Each spike generates 20 tokens from Llama 3.2 1B (4-bit) for "Hey, good morning! How's it going?", inside a Swift binary built with the Command Line Tools, three runs each.

| Runtime, in the app's process | Builds | Warm first token s | Tokens/s (warm) | Load s (warm) | Raw |
|---|---|---|---|---|---|
| mlx-swift-lm 3.33.0 (MLX) | yes, with one extra step | 0.07 | 184 | 0.32 | `raw/inapp-mlx.jsonl` |
| llama.cpp XCFramework b12818 (Q4_K_M GGUF) | yes | 0.08 | 131 | 0.26 | `raw/inapp-llama.jsonl` |
| MLX through `mlx_lm.server` (the bench's path, for comparison) | – | 0.04 | 167 | 0.7 | `raw/mlx-Llama-3.2-1B-Instruct-4bit.jsonl` |

- **mlx-swift-lm:** builds with SwiftPM, but the Command Line Tools have no Metal compiler, so the first run failed with `MLX error: Failed to load the default metallib. library not found` (`out/inapp-mlx-run.log`). Copying `mlx.metallib` from the Python mlx wheel in `.venv` (mlx 0.32.5; mlx-swift carries mlx core 0.32.4) beside the binary fixed it. The app, built with Xcode, compiles its own metallib, so level 1 does not need the copy.
- **llama.cpp XCFramework:** builds and runs; SwiftPM's own download of the binary artifact hung, so `Package.swift` points at a local copy fetched with `curl` (the command and checksum are in that file). About 30% slower than MLX on the same model.
- **WhisperKit (argmax-oss-swift 1.1.1):** builds in-process; it is the `whisperkit` engine in `swift/sttbench`. Its command-line tool's dependency, swift-argument-parser's manual plugin, fails to link against the Command Line Tools' PackagePlugin, so `sttbench` builds a vendored copy with the CLI targets removed (`swift/sttbench/vendor-patch-argmax.py`). FluidAudio (Parakeet and Silero) builds the same way, with its NemoTextProcessing binary fetched by `curl`.
- **What level 1 should take:** MLX in-process through mlx-swift-lm. It is the fastest of the three and runs the same `mlx-community` weights the bench measured, so the model table carries over; a server is not needed.

## Installed on the server, left in place for levels 1 to 3

- Python environment: `experiments/.venv` from `uv sync` (mlx-lm 0.32.2, pinned in `uv.lock`).
- MLX models in `~/.cache/huggingface/hub`: the ten `mlx-community/*-4bit` repos in the model table, plus `bartowski/Llama-3.2-1B-Instruct-GGUF` (Q4_K_M) for the llama.cpp spike.
- Speech models: WhisperKit's four Core ML models and FluidAudio's Parakeet v2 and Silero VAD, in their default caches; Apple's en-US speech assets.
- **Ollama: not installed** (refused, then not pursued by the settle-on-MLX choice above), so there are no pulled Ollama tags and no Ollama service.
- Nothing is running as a service; each model row's notes give the command that starts its server.

## Unknown, and what would settle it

- **Ollama and llama-server against MLX:** not pursued (settled on MLX); if it is ever wanted, one `brew install ollama llama.cpp` on the server and a rerun of the head to head.
- **Echo cancellation's real effect:** a run on his laptop with its microphone and speakers.
- **His voice:** word error and end-of-speech delays on his own speech, in his room, from levels 1 and 2.
- **Hosted timings and quality:** a working key (his open ask) and `voicebench openai` against each hosted row under a $1 cap.
- **Smart-turn (semantic end of turn):** not run; it needs onnxruntime or a Core ML conversion in Swift, and matters only if the silence timer cuts him off.
