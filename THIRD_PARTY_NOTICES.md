# Third-party notices

Voice Layer's own code is under the [MIT license](LICENSE).
This page names everything else it uses, who made it and under what terms.

This repository carries only the copied source files and the recordings named below.
`make` fetches the libraries and models from their makers' addresses onto your Mac, and each keeps its own license.
If you hand a built Voice.app to someone else, you are passing the libraries and the two turn models on, so pass their license texts on too.

## Copied source files

From [OpenSuperWhisper](https://github.com/my-monkeys/OpenSuperWhisper) v0.15.5, MIT, Copyright (c) 2024 OpenSuperWhisper:

- `app/Sources/VoiceAudio/ClipEdgePadding.swift`
- `app/Sources/VoiceAudio/QuietClipGain.swift`
- `app/Sources/VoiceAudio/TextTyping.swift`

Each file opens with the license in full and says what was changed.

## Models

Voice downloads speech models; the last row is downloaded only if you choose that model.

| Model | What it does | Made by | Terms |
| --- | --- | --- | --- |
| [Parakeet TDT 0.6b v2](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2) | speech to text | NVIDIA | [CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/) |
| [Parakeet TDT-CTC 110M](https://huggingface.co/nvidia/parakeet-tdt_ctc-110m) | listening for an app's own words | NVIDIA | [CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/) |
| [Parakeet Unified en 0.6b](https://huggingface.co/nvidia/parakeet-unified-en-0.6b) | words shown as you speak | NVIDIA | NVIDIA Open Model License, on NVIDIA's page; the [converted copy](https://huggingface.co/FluidInference/parakeet-unified-en-0.6b-coreml) Voice downloads says CC-BY-4.0 |
| [Paradee-8M](https://huggingface.co/FluidInference/paradee-8m-coreml) | voices Heart and Puck | sahilmahendrakar | Apache 2.0 |
| [Supertonic-3](https://huggingface.co/FluidInference/supertonic-3-coreml) | voices Female 1, Male 1 and Male 3 | Supertone | OpenRAIL-M, which forbids some uses: read its list before you build on it |
| Chatterbox Nano | one voice | Resemble AI | MIT |
| [Silero VAD](https://github.com/snakers4/silero-vad) | hears whether someone is speaking | Silero Team | MIT |
| [Smart Turn v3](https://huggingface.co/pipecat-ai/smart-turn-v3) | hears whether you have finished | Pipecat (Daily) | BSD 2-Clause |
| [Gemma 4 E2B](https://huggingface.co/mlx-community/gemma-4-e2b-it-4bit) | optional model on the Mac | Google | Apache 2.0 on Google's page; the converted copy names the [Gemma terms](https://ai.google.dev/gemma/terms) |

The Parakeet, Paradee, Supertonic and Chatterbox files are [FluidInference](https://huggingface.co/FluidInference)'s conversions of the makers' models to Core ML.
The conversion is the change made to them; Voice Layer makes none of its own.

## Libraries

| Library | Terms |
| --- | --- |
| [agent-link](https://github.com/revvu/agent-link) 0.1.0 | MIT |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) 0.18.4, with its [text processing](https://github.com/FluidInference/text-processing-rs) library | Apache 2.0; its `ThirdPartyLicenses` folder names what it carries |
| [ONNX Runtime](https://www.nuget.org/packages/Microsoft.ML.OnnxRuntime/1.32.0) 1.32.0 | MIT, Copyright (c) Microsoft Corporation |
| [HotKey](https://github.com/soffes/HotKey) 0.2.1 | MIT, Copyright (c) Sam Soffes |
| [ExceptionCatcher](https://github.com/sindresorhus/ExceptionCatcher) 2.2.1 | MIT, Copyright (c) Sindre Sorhus |
| [Yams](https://github.com/jpsim/Yams) 6.4.1 | MIT, Copyright (c) JP Simard |
| [MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk) 1.0.0 | moving from MIT to Apache 2.0; its license file gives both |
| [Hummingbird](https://github.com/hummingbird-project/hummingbird) 2.29.0 | Apache 2.0 |
| Apple's, Swift's and the Swift Server group's packages (`swift-*` and `async-http-client` in [`app/Package.resolved`](app/Package.resolved)) | Apache 2.0 |

The `VoiceLayerKit` library that other apps add brings none of these with it.

## Recordings

The spoken test clips in `app/Tests` and `experiments` were made with Paradee's Heart and Puck voices (Apache 2.0).
They are synthetic: nobody was recorded.

## Names

Voice Layer is an independent project, not affiliated with Anthropic, OpenAI, Google, NVIDIA, Apple or any other company named here.
