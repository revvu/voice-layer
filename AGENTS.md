# Voice Layer

Context for agents working on Voice Layer.

## Purpose

A voice loop you talk to and that talks back, conversationally, in near real time: speech in on the Mac, a swappable model, speech out on the Mac; the README's flowchart is the picture.
The loop alone is the product and stands on its own; it reaches another app only through that app's command-line tools, which the model can call.
It comes in two modes: the window app, and beside another app, through a small config file naming that app's command-line tools.
The goal is the fast, free end of the spectrum: a reply within a few seconds, with speed and freeness ahead of answer quality.

## Where things are

- The app, the experiments and the design exports live in this repo; each task names its folder.
- [docs/architecture.md](docs/architecture.md) is the map of the code, and [examples/groceries](examples/groceries/README.md) is the example app, built in the pull request checks.
- A new library or model gets a row in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md), and a change to what is kept or sent updates [docs/privacy.md](docs/privacy.md).

## Rules

- Free first: models that run on the laptop, or free hosted tiers.
  A paid API is allowed only when its cost stays around a dollar a month at most, and only with a key the person running it provides; no key, token or secret is ever committed.
- Speech in and speech out stay on the device: Apple's speech recognition or WhisperKit, and the Mac's own voices as Reading for Nerds uses them (revvu/reading-for-nerds, `Sources/ReadingForNerds/Speaker.swift`).
- The model runs only the command-line tools the app's config names, never a shell or any other program; [docs/voice-layer-apps.md](docs/voice-layer-apps.md) is the one home of the config's fields.
