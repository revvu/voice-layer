# Voice Layer

A voice loop for the Mac: you talk, a model you choose answers aloud within a few seconds, and it can work any app that has a command-line tool.

<p>
<img src="docs/images/voice-listening.png" width="250" alt="Voice's window while it listens: the model's name at the top, a blue circle in the middle and a Stop button.">
<img src="docs/images/voice-speaking.png" width="250" alt="The same window while Voice speaks: a black circle and a Stop button.">
<img src="docs/images/groceries.png" width="250" alt="The example app, Groceries: a list of four items above a pill that takes typing or speech.">
</p>

Voice listening, Voice speaking, and [the example app](examples/groceries/README.md) you can add to by voice.

It is for people who use a Mac, are at home in a terminal, and want to talk to their own apps or build one that can be talked to.
It is built for its author and free for you to reuse; nobody promises to answer an issue or accept a change.

## What you need

- A Mac with **Apple silicon** and **macOS 26** or later.
- The Command Line Tools with Swift 6.2 or later (`xcode-select --install`). There is no ready-made download: you build it, without Xcode.
- About 2 GB of speech models, downloaded once: 1.5 GB of voices at install and 0.5 GB of speech to text at the first Talk. Showing words as you speak, which an app can ask for, adds 0.7 GB the first time.
- One model to talk to:

| Model | Runs | Cost | Good for |
| --- | --- | --- | --- |
| Claude Opus, where a fresh install starts | through [agent-link](https://github.com/revvu/agent-link) and your Claude Code | counts against your Claude plan | working apps: 28 of 30 test requests right |
| Claude Haiku | the same way | counts against your Claude plan | quicker talk: 21 of 30 |
| GPT-6.3-Astra, GPT-6-Luna | through agent-link and your Codex | counts against your ChatGPT plan | using a ChatGPT plan: 24 and 13 of 30 |
| Gemma 4 E2B | on your Mac, a 3.6 GB download | free | talk only: it cannot work an app |

Voice Layer adds no charge of its own.

## Start

With agent-link installed and Claude Code signed in:

```sh
git clone https://github.com/revvu/voice-layer.git
cd voice-layer/app
make install
```

Click **Talk**, say something, click **Stop**.
The [quick start](docs/quick-start.md) has every step, including agent-link, Codex, the free model and talking to an app.

## How it works

```mermaid
flowchart LR
    IN["Your speech<br/>to text on the Mac"] --> MODEL["The model you pick"]
    MODEL --> OUT["A spoken reply<br/>from a voice on the Mac"]
    MODEL --> TOOL["An app's own<br/>command-line tools"]
    MODEL --- LINK["agent-link<br/>runs Claude Code or Codex on the Mac"]
```

Your speech becomes text on the Mac, the model answers, and a voice on the Mac speaks each sentence as soon as it is ready.
Your speech never leaves the Mac; the text goes to the model you picked, and [the privacy page](docs/privacy.md) says exactly what is sent and kept.
The model is the one part you trade: a light, fast one for a quick reply, a slower one for a better answer.

agent-link is a small program that runs Claude Code or Codex, on the sign-in you already have, for the apps on your Mac.
Claude also runs without it, on the picker's "(direct)" rows.

Use it two ways:

- **The window**: click to talk, or go hands-free, let it notice when you stop, and interrupt it mid-reply.
- **Beside another app**: tap Control-Option-V, talk, and tap again to talk to the app in front.

## Working an app

Voice Layer reaches an app through the app's own command-line tools and nothing else.
One small file in `~/.config/voice-layer/apps` names them.
An app with no file gets plain conversation.

- The model can run only the tools that file names, never a shell, and never reads the screen.
- The tools run with your own permissions, so add only programs you trust with any argument ([what to know first](SECURITY.md#an-apps-tools-run-as-you)).
- Commands run without asking. One that destroys something can be [held by the app's tool](docs/voice-layer-apps.md#commands-that-destroy-something) until you say yes.

To make an app for it, start from [the example](examples/groceries/README.md) and [the guide](docs/voice-layer-apps.md).

The models that run on the Mac are not yet strong enough to work an app.
On 30 spoken requests to a date and a calendar tool, the best of them, Ministral 3 8B, got 21 right and Claude Opus 28; Gemma 4 E2B ran no command at all ([the results](experiments/toolcalls/RESULTS.md)).

## Documents

| Page | For |
| --- | --- |
| [Quick start](docs/quick-start.md) | installing it and the first conversation |
| [The app's guide](app/README.md) | every setting, hands-free, dictation and voices |
| [Building an app for Voice Layer](docs/voice-layer-apps.md) | the config file, the `voice` command and the Swift library |
| [The example app](examples/groceries/README.md) | a small whole app to copy |
| [How it is put together](docs/architecture.md) | finding your way in the code |
| [voice-serve](docs/voice-serve.md) | reaching an app from another device, as text |
| [Privacy](docs/privacy.md) and [security](SECURITY.md) | what is sent and kept, and what a tool can do |
| [Vision](VISION.md) | what it is for, and what it refuses |
| [Experiments](experiments/README.md) and [design](design/README.md) | the measurements and the drawings behind it |

## License

[MIT](LICENSE).
The speech models and libraries it downloads have their own terms, some with limits on use: see [the third-party notices](THIRD_PARTY_NOTICES.md).
Want to change something? Read [CONTRIBUTING.md](CONTRIBUTING.md) first.

Voice Layer is an independent project, not affiliated with Anthropic, OpenAI or Google.
You use Claude Code and Codex under your own agreement with Anthropic or OpenAI, and a personal plan's terms can limit [what you build for other people on it](https://code.claude.com/docs/en/legal-and-compliance).
