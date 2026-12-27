# voice-serve: Voice Layer on a server, with text in and out

This is a separate, optional install for another device to talk to an app; the app on your Mac does not need it.
Its commands run from `app/`.

`voice-serve` is Voice Layer with no microphone and no voice, for something off the laptop (the iPhone, first) to talk to an app through it.
A client sends a turn as text for a named app and fetches the reply as text, one sentence at a time as each is ready; the client turns speech into text and speaks the reply itself.
Each turn runs in that app's own conversation, with the app's file, its tool rules and the model, exactly as a level 1 turn does in the window app.
It listens only on the server's loopback and has no sign-in of its own.
To reach it from another device, put it behind something that admits only your devices, such as a private network or a proxy with authentication; never expose it to the internet.

Install on the server:

```sh
make server-install   # make app; copy to ~/Applications (no voices, no window); LaunchAgent com.revvu.voice-serve, started at once, on 127.0.0.1:7350
```

`SERVE_PORT` overrides the port.
It logs to `~/Library/Logs/voice-serve.log`: one line per turn's lookup and end, and one per turn refused, never the words.

## The two requests

The examples talk to a made-up app, `com.example.date`, with the date sample, which needs no access to anything of yours.
Put it on the server (`-n` keeps a file already there):

```sh
mkdir -p ~/.config/voice-layer/apps
cp -n samples/date/voice-layer.json ~/.config/voice-layer/apps/com.example.date.json
```

Send a turn: `POST /apps/<bundle id>/turns`, the words as the body (plain UTF-8 text).

```sh
curl -X POST --data "What day of the week is it today?" http://127.0.0.1:7350/apps/com.example.date/turns
{"turn":"3f2a9c01b7de"}
```

Fetch sentence `n` of that turn, from 0: `GET /turns/<turn>/sentences/<n>`.
It waits until sentence `n` is ready, so fetch 0, 1, 2… one after another until the answer is the end.

```sh
curl http://127.0.0.1:7350/turns/3f2a9c01b7de/sentences/0
{"sentence":"Today is Friday."}
curl http://127.0.0.1:7350/turns/3f2a9c01b7de/sentences/1
{"end":true}
```

Every answer is one of these, small JSON objects a Shortcut reads with Get Dictionary Value:

| Answer | When |
| --- | --- |
| `200 {"turn": "<id>"}` | a turn was sent, whatever its words or app |
| `200 {"sentence": "…"}` | sentence `n` of the turn |
| `200 {"end": true}` | the reply ended with `n` or fewer sentences |
| `404 {"end": true}` | no such turn: unknown, or replaced by a newer one |
| `403 {"error": "…"}` | a web page sent the turn, so none was started |

A turn is refused when it carries an `Origin` header, or a `Sec-Fetch-Site` header other than `none`: browsers put these on what a web page sends, and without the check any website open on a device that can reach the server could talk to an app here.
curl and Shortcuts send neither.
voice-serve has no web page of its own; one that sends turns would need its address let through.

Everything else is a sentence of a turn, so a client needs no other shape:

- An app with no file on the server: "No Voice Layer file for com.example.date on the server." Unlike the window app, which falls back to the plain conversation, voice-serve refuses: every turn is for a named app.
- A file it refuses: "The Voice Layer file for … is refused:" and the field at fault.
- A turn sent while another is answering: "Still answering the last one." (one turn at a time on the server; the running turn is kept and still fetchable).
- An empty body: "I didn't get any words."
- A turn with no new sentence for 60 seconds ends with "That didn't work." as its last sentence.
- Claude's own lines, as the window app speaks them: "Sign in to Claude Code.", "Claude's limit is reached.", "That didn't work."

Only the latest turn's sentences are kept, until the next turn is sent.
An app's conversation lasts as long as voice-serve runs; a restart, or a change to the app's file or VOICE.md, starts it fresh.
A held command (the guide's "Commands that destroy something") runs on a following turn that is a plain "yes", as in the window app.

## The model

voice-serve answers with the server's saved pick, the same setting the window app saves, else the start model, Claude Opus.
The server runs no agent-link, so an agent-link pick answers on its direct row (Claude Opus through agent-link answers as Claude Opus (direct)); `--model` naming an agent-link row is taken as it is.
A Codex pick has no direct row and stays as picked, so it answers only where agent-link runs.
To change it on the server, then restart voice-serve:

```sh
defaults write com.revvu.Voice model claude-haiku-5-5
launchctl kickstart -k gui/$(id -u)/com.revvu.voice-serve
```

`--model ID` and `--apps-folder DIR` override both for a run by hand, as voice-check's do; `--port` sets the loopback port.
