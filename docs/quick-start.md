# Quick start

This takes you from nothing to talking to a Mac app you can change by voice.
Set aside a while for the first install: it downloads about 1.5 GB of speech models and builds the app from source.

## What you need

- A Mac with Apple silicon and macOS 26 or later.
- The Command Line Tools with Swift 6.2 or later: `xcode-select --install`. Xcode is not needed.
- About 5 GB free: 2 GB of speech models, and the rest for the build, which you may delete afterwards.
- A model to talk to, any one of these:

| Model | You need | What it costs |
| --- | --- | --- |
| Claude Opus or Haiku | [Claude Code](https://code.claude.com/docs/en/setup) 2.1.322 or later, signed in | counts against your Claude plan |
| GPT-6.3-Astra or GPT-6-Luna | Codex (codex-cli) 0.177.4 or later, signed in with ChatGPT | counts against your ChatGPT plan |
| Gemma 4 E2B | [uv](https://docs.astral.sh/uv/) and 3.6 GB more disk | free; it runs on your Mac, for talk only: it cannot work an app |

A fresh install starts on Claude Opus, because it was the best of the models measured at working an app's tools ([the results](../experiments/toolcalls/RESULTS.md)).

## 1. Install agent-link

[agent-link](https://github.com/revvu/agent-link) is a small program that runs Claude Code or Codex for the apps on your Mac.
Voice's first choice of model, and both Codex models, go through it.
Voice builds against its version 0.1.0; [its own set-up steps](https://github.com/revvu/agent-link/blob/0.1.0/README.md#set-up) say what it needs and what `make uninstall` leaves behind.

```sh
git clone https://github.com/revvu/agent-link.git
cd agent-link
make install
export PATH="$HOME/.local/bin:$PATH"   # if your shell does not look there yet
agent-link accounts
cd ..
```

`default` should say ready for Claude Code, or `codex` for Codex.
If it does not, sign in with `claude` or `codex login`, and look again.

You can skip this step and pick a Claude row marked "(direct)", or Gemma, in step 3.

## 2. Install Voice

```sh
git clone https://github.com/revvu/voice-layer.git
cd voice-layer/app
make install
```

It builds Voice, puts it in `~/Applications`, downloads the voices and opens the window.
The build signs Voice with your Apple Development identity if you have one, and the Mac may ask to use it.
`make install SIGN=-` never looks for one; the Mac then asks for the microphone again after each rebuild.

## 3. Talk

1. Click **Talk** and allow the microphone. The first time, Voice downloads its speech-to-text model, about 0.5 GB, so give it a minute.
2. Say something, then click **Stop**. Voice answers aloud, usually within a few seconds.
3. To change the model, click its name at the top. A row that is not ready says what it needs, such as "Start agent-link" or "Sign in to Claude Code".

For Gemma, start its server first and leave it running:

```sh
cd experiments    # from the top of voice-layer
uv sync
uv run mlx_lm.server --model mlx-community/gemma-4-e2b-it-4bit --port 8080
```

## 4. Talk to an app

The example is a grocery list with a window, a command-line tool and a file that tells Voice about the tool.

```sh
cd examples/groceries    # from the top of voice-layer
make install
```

1. Click the Groceries window, so it is in front.
2. Tap **Control-Option-V**, say "Add milk, eggs and bread", and tap again. The items appear in the window.
3. Tap, say "Remove the eggs", and tap again. Voice asks before it removes anything. Tap, say "Yes", and tap again.

[The example's page](../examples/groceries/README.md) shows how each part is made, and `make uninstall` there removes it.

## Next

- [Building an app for Voice Layer](voice-layer-apps.md): put voice on an app of your own.
- [The app's guide](../app/README.md): hands-free, dictation, voices and settings.
- [Privacy](privacy.md): what stays on your Mac, what goes to the model, and how to remove everything.

## If something does not work

| You see or hear | Do this |
| --- | --- |
| "Start agent-link." | Run `make install` in agent-link again, then `agent-link accounts`. |
| "Install Claude Code.", "Update Claude Code." or "Sign in to Claude Code." | Do that in a terminal, then try again. |
| "Claude's limit is reached." | Your plan's limit is used up: wait for it to reset, or pick another model. |
| The model talks but does nothing in the app | Pick Claude Opus. The models that run on the Mac were not strong enough at this. |
| The app is not recognised | Open Console, filter on "Voice: active app" and tap the hotkey: the line names what is wrong with the app's file. |
| The build cannot find `Testing` | Put `DEVELOPER_DIR=/Library/Developer/CommandLineTools` in front of `make`. |
