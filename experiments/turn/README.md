# Turn detection bench

Brindle stands in for the name of the author's own app, which is not published; the name was changed in the recorded transcripts too, spelling slips included.

Which way of hearing works on the author's own voice, in his room: each option runs over his 40 recorded clips (4 Dec 2026, 20 through AirPods, 20 through the laptop's microphone), and one table compares them.
It answers three questions: is anyone speaking, has he finished, and is it meant for Voice.
The results are in [RESULTS.md](RESULTS.md), with the reason the laptop's log showed no Voice line.
Nothing in the app changes; a winner's way into the app is a later task, after his pick.

## The clips stay out of git

The clips are read by absolute path from `~/voice-clips/` (`VOICE_CLIPS` overrides it), and every copy goes under `$BENCH_OUT` (by default `turn/.out/`), never into the repo.
Only numbers and clip ids are committed: `labels.json` and `raw/*.jsonl` hold no words, and `.gitignore` ignores `*.wav` here.

## Run it

From the repo root, on the server, with the app built (`make -C app app`):

```sh
cd experiments/turn
uv run python common.py          # padded copies: each clip + 5 s of that mic's room sound; b03 looped to 30 s
uv run python label.py           # labels.json and one waveform plot per clip in $BENCH_OUT/labels/
uv run python bench.py           # raw/detectors.jsonl, raw/smart-turn.jsonl, raw/kws.jsonl
uv run python bench.py smartturn # raw/smart-turn.jsonl alone: Smart Turn on each pair in PAIRS (silero 0.7, ten 0.3)
cd ../.. && experiments/turn/shipped.sh && cd experiments/turn   # voice-check: converse, wake name, wake jev
uv run python shipped.py         # raw/shipped-*.jsonl, numbers only, on clip time
make -C ../../app vendor && swift build -c release --package-path wakefix   # the wake-fix recognisers
uv run python wakefix.py clips   # 16 kHz whole-clip copies under $BENCH_OUT/wakefix/
wakefix/run.sh                   # each recogniser on each whole clip; transcripts stay in $BENCH_OUT
uv run python wakefix.py         # raw/wake-fixes.jsonl, numbers only
uv run python report.py          # RESULTS.md
uv run pytest -q                 # the end rule's parity with voice-check, and the scoring
```

`shipped.sh` takes about two hours. The converse run waits up to 90 s on a clip that never starts a turn. The name and Jev runs give each clip its own voice-check run, followed twice by the room clip, so that every wake decision is filed under the clip it heard: in one long run, voice-check moves to the next clip at the first wake line, and a clip with two segments pushes every later decision onto a later clip.
Its Jev run reads the TypeSafe key with `security` into voice-check's environment, as `experiments/wake/run.sh` does; the key is never written to a file.

## What is custom, and why

- `endrule.py`: a Python copy of the app's end rule (TurnTimer and LevelDetector in `app/Sources/VoiceCore/EndOfSpeech.swift`), so every detector is judged by the same timer and the table compares hearing, not timers. It is the app's own rule, so no library has it. `test_endrule.py` freezes it: it matches voice-check's segments on the padded laptop clips to the frame.
- `score.py`: found, false turns, start lag, end delay, never ended and early cuts against the labels. VAD benchmarks score frames, not turns against a labelled end with pauses inside. `test_score.py` freezes it on hand-made cases.
- `bench.py`'s Smart Turn loop: the way Pipecat uses Smart Turn (ask at 0.2 s of silence, end at 3 s whatever it says), written out because Pipecat's analyzer needs Pipecat's pipeline around it.
- `wake.py`: the app's wake rule (a turn goes to Voice when said to Voice, to the app it names, else to the active app) and its scoring over the clip groups, shared by the Dec 4 rows and the wake fixes. It is the app's own rule over these clips, so no wake-word or intent benchmark scores it. `test_wake.py` freezes it.
- `wakefix.py` and `wakefix/` (a small Swift package on the app's vendored FluidAudio): each recogniser on whole clips, through each engine's own documented API, and the fixes' numbers. No library runs these engines side by side on one person's clips.
- Fix B2 ran once from a scratch copy of the app's Jev request in `$BENCH_OUT/wakefix/b2.py` (never app/, never committed): 36 calls, its numbers in `raw/wake-fixes.jsonl`.
- Everything else is each project's own package at its documented defaults.

## The options

Licences and versions checked on each project's own page on 4 Dec 2026.

| Option | Package and version | Licence | Notes |
|---|---|---|---|
| Shipped loudness line | the app, via voice-check (origin/main e369aec) | the repo's | LevelDetector, -45 dBFS, 32 ms frames; TurnTimer 0.3 s / 0.7 s |
| WebRTC VAD | webrtcvad-wheels 2.0.14.post1 | MIT (WebRTC's code BSD) | modes 0 to 3, 30 ms frames at 16 kHz |
| Silero VAD | silero-vad 6.3 (its ONNX model) | MIT | its 32 ms chunks; also at 256 ms chunks, the app's FluidAudio size, emulated as the highest of eight 32 ms scores (FluidAudio's Core ML model pools them internally) |
| Silero through sherpa-onnx | sherpa-onnx 2.0.3, with silero-vad 6.3's model file | Apache-2.0 | sherpa's own `silero_vad.onnx` download is the older v4 model, so the same file as the Silero row is used; sherpa's hysteresis set to zero |
| TEN VAD | ten-vad 1.0.6.10 | Apache-2.0 with Agora's conditions: "You may Deploy the ten-vad solely to create and enable deployment of your Application(s) solely for your benefit and the benefit of your direct End Users", and not to compete with Agora | personal use, no account: allowed; 16 ms hops |
| Apple SoundAnalysis | macOS 26.5.2, `SNClassifySoundRequest(.version1)`, `soundanalysis.swift` | system framework | the "speech" class; default window 3 s, and the shortest it allows (0.5 s) as the tuned row |
| Smart Turn v3.2 | pipecat-ai/smart-turn-v3, `smart-turn-v3.2-cpu.onnx` (rev f766f81d3c, pinned in bench.py since 5 Dec 2026), onnxruntime 1.32.0, transformers 4.57.1's Whisper features | BSD-2-Clause | asked once per silence at 0.2 s, 3 s of silence ends a turn anyway (Pipecat's defaults); on TEN at 0.3 (4 Dec) and on Silero at 0.7 (5 Dec), the two pairs |
| Name check | the app, `voice-check --wake name` | the repo's | apps named Brindle (the list sample, renamed) and Clock (the clock sample) open |
| Jev | the app, `voice-check --wake jev`, TypeSafe | paid API, his key | about $42 per billion input tokens (typesafe.ai, 3 Dec 2026, from experiments/wake/RESULTS.md) |
| FluidAudio custom vocabulary (fix A1) | FluidAudio 0.18.4 (the app's vendored copy), `VocabularyBoostingSession` with `CtcModels` `.ctc110m`: FluidInference/parakeet-ctc-110m-coreml (rev accdafd8cf), from nvidia/parakeet-tdt_ctc-110m | FluidAudio Apache-2.0; the CTC model CC-BY-4.0 (its model card) | a CTC keyword spotter over a second, 99 MB encoder rescores Parakeet's transcript (NeMo's CTC word spotter, arXiv 2406.07096); terms Brindle and Clock |
| Apple contextual strings (fix A2) | macOS 26.5.2 Speech, `SpeechAnalyzer` + `SpeechTranscriber`, `AnalysisContext.contextualStrings[.general]` via `setContext` | system framework | Apple's documentation ties contextual strings to `DictationTranscriber`, also run (`.shortDictation` preset) |
| Jev told the active app (fix B2) | TypeSafe `jev-latest`, a scratch copy of the app's request | paid API, his key | one line naming the active app before the text; 36 calls on the laptop clips |
| Keyword spotter | sherpa-onnx 2.0.3, `sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01` | Apache-2.0 (the model's README) | keywords BRINDLE and CLOCK given as text, tokenized with its BPE model; no per-word training |

Licences and versions of the 5 Dec rows checked on each project's own page on 5 Dec 2026 (FluidAudio's LICENSE, the Hugging Face model cards, Apple's Speech documentation).

Other ways to bias a recogniser toward the open apps' names, surveyed without runs: sherpa-onnx's hotwords (contextual biasing for its transducer models in modified beam search, Apache-2.0); a prompt for Whisper or WhisperKit (prior text that nudges the decoder toward words, MIT); NeMo's word boosting with its CTC word spotter (Apache-2.0), which FluidAudio's custom vocabulary ports.
Only engines the app already vendors were run: any other would put a second speech recogniser in the app.

The labels come from torchaudio 2.8.0's CTC forced aligner over wav2vec 2.0 base 960h (fairseq's weights, MIT), given the words he read; Whisper small.en (Apache-2.0 on its model card) was used only to check the two clips the aligner could not place.
