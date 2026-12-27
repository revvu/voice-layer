# Contributing

Voice Layer is built for its author and free for you to reuse.
Nobody promises to answer an issue or accept a change.
If it is useful to you, the surest way to get what you want is to fork it: the [MIT license](LICENSE) lets you.

Issues and pull requests are still open.
A short bug report with your macOS version, the model you picked and what Console shows for "Voice" is the most useful kind.
Read the log lines before you paste them: they name your apps.

## Build and test

You need macOS 26 on Apple silicon and the Command Line Tools with Swift 6.2 or later (`xcode-select --install`).
Xcode is not needed.

```sh
make -C app test                  # the app and the library
make -C examples/groceries test   # the example's tool
```

If `xcode-select -p` names Xcode, put `DEVELOPER_DIR=/Library/Developer/CommandLineTools` in front: the Makefile uses the Command Line Tools' copy of Swift Testing.

The first run fetches the libraries and the models it needs.
The tests call no hosted model, spend no plan and need no key.
GitHub runs them on macOS 26 for every pull request, with no secrets.

## What fits

[VISION.md](VISION.md) says what Voice Layer is for and what it refuses.
In short:

- It reaches an app only through the command-line tools in that app's file, with no special case for any one app.
- Speech stays on the Mac.
- A claim that a model works comes with a measured run.
- No key, token or secret is ever committed.

## Pull requests

- Keep each to one change, with a test that fails without it.
- Update the page that describes what you changed: [docs/voice-layer-apps.md](docs/voice-layer-apps.md) is the one home of the config file, [app/README.md](app/README.md) of the app, and [docs/privacy.md](docs/privacy.md) of what is kept and sent.
- A new library or model needs a row in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
- Name commits `type: summary`, such as `fix: keep the last word of a take`.

Your contribution is under this repository's MIT license, as GitHub's terms set by default.
Report a security problem as [SECURITY.md](SECURITY.md) says, not in an issue.
