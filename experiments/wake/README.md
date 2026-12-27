# Wake by name: survey

The prototype wake mode (`defaults write com.revvu.Voice wakeMode name`, level 2 only) asks two questions of each stretch of speech Level 2 already cuts out:
does it open with an app's name, and is he done?
This page surveys how others answer each, and names the pick the app ships.
The clip run that measured the picks is [RESULTS.md](RESULTS.md).

Criteria, in order: works for names that come from config files at run time (no per-name training); runs on the Mac, offline; builds with the Command Line Tools alone; a licence that allows personal use with no account or activation; maintained; least new code.

Each licence, status and build claim below was checked on the project's own pages on 3 Dec 2026, except where a row says "not verified".

## Picks

- **Wake: the transcript route.** The segment is written down by the speech to text the app already ships (Parakeet through FluidAudio), and the existing `AppName.match` checks whether its opening words are a config's name.
  Why: it needs no new dependency, any name works the moment its config exists, and it already decides level 1's named turns, so one rule decides both.
  On the clip run it woke on 10 of 10 addressed clips, on none of 20 others, and decided 0.07 s (median) after the end of speech.
  The cost: every segment the room produces is written down on the Mac before it is dropped; an always-on keyword spotter would only write down segments that open with a name.
  sherpa-onnx's keyword spotter is the first upgrade if real rooms show that cost or false wakes; it was not spiked, since it does not rank above a default that measured no misses.
- **End of turn: keep Level 2's quiet timer** (0.7 s of quiet, by loudness).
  Why: he said the turn "would end when I go quiet"; on the clip run it ended 0.69 s (median) after the true end with no early ends, the same as Level 2's own run.
  Smart Turn v3.2 is the upgrade path, and only to hold a turn open through a mid-thought pause; no clip showed that failure, so it was not built.

## Wake: noticing an app's name

| Candidate | What it is | Licence | Maintained | Builds here | Measured |
|---|---|---|---|---|---|
| **Transcript + `AppName.match`** (pick) | The shipped Parakeet writes the segment down; a word-prefix compare checks it against the config names | Already shipped (Parakeet through FluidAudio, the app's default speech to text); the compare is the app's own | In the app | Yes: already a dependency | 10/10 woken, 0/20 false, 0.07 s to decide ([RESULTS.md](RESULTS.md)) |
| Apple contextual strings | `SFSpeechRecognitionRequest.contextualStrings` (macOS 10.15+), and `AnalysisContext.contextualStrings` on macOS 26's SpeechAnalyzer, bias ordinary transcription toward up to 100 short phrases | System framework | Apple | Yes (system) | Not run. An aid to the transcript route, not a detector. Apple documents the macOS 26 form only with `DictationTranscriber`; whether it biases `SpeechTranscriber`: not verified. Parakeet already wrote "Kestrel" right on every clip |
| sherpa-onnx keyword spotter (k2-fsa) | Open-vocabulary streaming keyword spotting on ONNX Runtime: "you can specify any keywords without re-training the model" | Code Apache-2.0; the English KWS model's licence: not verified | v2.0.3, 22 Nov 2026; commits 3 Dec 2026 | Likely: an official root `Package.swift` pulls prebuilt macOS xcframeworks; Swift examples build with `swiftc`. Not built here | Not run. Keywords are given as model tokens, made with a Python tool; whether the C/Swift API takes plain text: not verified. Adds a second always-on model beside speech to text |
| Vosk grammar recogniser (alphacep) | Kaldi recogniser restricted to a phrase list, changeable at run time on small models | Apache-2.0 (code and small English model) | Last release v0.3.50, Apr 2024; commits Dec 2026 | Unclear: no Swift binding and no macOS library in the releases; the C library would be built from source. Not built here | Not run |
| openWakeWord | Small per-word classifiers over a shared speech embedding | Code Apache-2.0; pretrained models CC BY-NC-SA 4.0 | v0.6.0, Feb 2024 | Python only | Not run. Ruled out on paper: every new name needs its own trained model |
| Picovoice Porcupine | Commercial on-device wake-word engine; custom words trained in their web console | Apache-2.0 repo, but the engine needs an AccessKey from an account | v4.0, Dec 2025 | macOS C SDK exists; Swift on macOS not verified | Not run. Ruled out on paper: an account and an access key for every use; a forum post quoting Picovoice says free keys stop on 30 Jun 2026 (not on Picovoice's own pages) |

## End of turn: noticing he is done

| Candidate | What it is | Licence | Maintained | Builds here | Measured |
|---|---|---|---|---|---|
| **Level 2's quiet timer** (pick) | 32 ms loudness frames; a turn ends after 0.7 s below -45 dBFS | The app's own | In the app | Yes: shipped | 0.69 s median after the true end, 0 early ends on 30 clips ([RESULTS.md](RESULTS.md)); voice-level-2 measured 0 false ends on paused clips |
| Silero VAD | A small voice-activity model | MIT | v6.3, 23 Nov 2026 | Yes: already a dependency through FluidAudio | Measured in voice-level-2: its 256 ms chunks cut a paused clip at a 0.5 s pause, or ended up to 1.065 s late at 0.7 s; the timer won |
| Pipecat Smart Turn v3.2 | An audio model (Whisper Tiny backbone, about 8 MB int8 ONNX) that judges whether a pause ends the turn; meant to run after a VAD sees silence | BSD-2-Clause (code and weights) | Model updated Jan 2026; commits Nov 2026 | Not without new work: ONNX Runtime from Swift and Whisper's feature extraction rewritten; not built here | Not run: no clip ended early, so there is no failure for it to fix. The upgrade path if his real pauses cut him off |
| LiveKit turn detector | A text model (from Qwen2.5-0.5B) that reads the transcript and judges the end of turn | LiveKit Model License: "can only use them together with the LiveKit Agents framework" | Updated Feb 2026 | Ruled out by its licence | Not run |

## How Alexa does it

A small keyword model on the device listens all the time; when it fires, the audio from about half a second before the word goes to the cloud for a second check by a larger model, which can cancel the capture.
The end of the request is judged by a model that combines the sound, the recogniser's running words and the pause, and later work adds a second pass that checks an end before it is accepted.
What applies here: the two-stage shape.
This prototype's transcript route is the second, larger check run on every segment, with no small first stage; the quiet timer is the plain pause rule that Alexa's end model improves on.

## Sources

- sherpa-onnx: https://github.com/k2-fsa/sherpa-onnx, its [Package.swift](https://github.com/k2-fsa/sherpa-onnx/blob/master/Package.swift), [swift-api-examples](https://github.com/k2-fsa/sherpa-onnx/tree/master/swift-api-examples), [KWS docs](https://k2-fsa.github.io/sherpa/onnx/kws/index.html)
- Vosk: https://github.com/alphacep/vosk-api, https://alphacephei.com/vosk/models
- openWakeWord: https://github.com/dscripka/openWakeWord
- Porcupine: https://github.com/Picovoice/porcupine, https://picovoice.ai/docs/porcupine/, https://community.home-assistant.io/t/fyi-picovoice-confirmed-free-tier-accesskeys-will-stop-working-after-june-30-2026/1012744
- Apple: [contextualStrings](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/contextualstrings), [AnalysisContext.contextualStrings](https://developer.apple.com/documentation/speech/analysiscontext/contextualstrings), [DictationTranscriber](https://developer.apple.com/documentation/speech/dictationtranscriber)
- Smart Turn: https://github.com/pipecat-ai/smart-turn, https://huggingface.co/pipecat-ai/smart-turn-v3
- LiveKit turn detector: https://huggingface.co/livekit/turn-detector
- Silero VAD: https://github.com/snakers4/silero-vad
- Alexa: [wake-word research](https://amazon.science/blog/amazon-alexas-new-wake-word-research-at-interspeech), [cloud wake-word verification](https://developer.amazon.com/docs/alexa-voice-service/enable-cloud-based-wake-word-verification.html), [end-of-utterance detection](https://www.amazon.science/publications/combining-acoustic-embeddings-and-decoding-features-for-end-of-utterance-detection-in-real-time-far-field-speech-recognition-systems), [endpoint arbitration](https://arxiv.org/abs/2401.08916)
- Level 2's own measurements: [../RESULTS.md](../RESULTS.md), "End of speech (level 2)".
