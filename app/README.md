# Voice, levels 1 to 3: click to talk, hands-free, or interrupt any time

A native macOS app you talk to and that talks back.
At level 1, click Talk, say something, click Stop: your words become text on the Mac, a fast model streams a reply, and the Mac's own voice starts speaking as soon as the reply's first sentence is ready.
At level 2 you just talk: it notices when you stop, answers, and listens again.
At level 3 you can also talk over it: it stops speaking at once and listens to you.
It remembers the last six exchanges until it quits, you change the model, or you talk to it from another app.
The model control at the top opens the picker: the models the experiments measured (`../experiments/models.json`), speech to text, and the voice.

## Install it (on your laptop)

The [quick start](../docs/quick-start.md) is the short way through; this section has the details.

1. macOS 26 or later (`make install` refuses with a message on anything older).
2. The Command Line Tools: `xcode-select --install`. Xcode is not needed.
3. Clone the repo: `git clone https://github.com/revvu/voice-layer.git`.
4. In `voice-layer/app`: `make install`. It builds Voice.app, copies it to `~/Applications` and opens it. The first build fetches FluidAudio, ONNX Runtime and the two turn models, and takes a few minutes.
   Before opening Voice it runs `Voice --prepare-voices`, which downloads FluidAudio's voice models (about 1.5 GB the first time) and loads each once, so their slow first compile for the Neural Engine happens here, not when Voice opens or first speaks: the first install takes some extra minutes, later ones a few seconds per model.
   The app icon comes from Paper board V20 (`Icon/AppIcon.png`, its export; `../design/README.md`), and `make app` builds it into the app; if the Dock still shows a blank icon after an install, `killall Dock` refreshes it.
5. Allow the microphone when you first click Talk.
6. A fresh install starts on Claude Opus, through agent-link and the Claude Code you are signed in to (next section); a model you picked before stays your pick.
   The picker offers three models: Gemma 4 E2B on the laptop (recommended for conversation), Claude Opus (recommended for work, an app's tools) and Claude Haiku, each Claude model twice: through agent-link, and direct, named "(direct)"; below them come two Codex models, GPT-6.3-Astra and GPT-6-Luna, through agent-link only (section after next); the experiments keep every other measured row in `experiments/models.json`, and the app's list lives in `Sources/VoiceCore/ModelsFile.swift` (`ModelsFile.offered`).
   A saved pick of a model no longer offered opens on Claude Opus through agent-link.
   To talk to Gemma 4 E2B on the laptop, pick it in the picker and start its server (MLX), leaving it running while you talk:
   `cd voice-layer/experiments && uv sync && uv run mlx_lm.server --model mlx-community/gemma-4-e2b-it-4bit --port 8080`
   (needs `uv`: `brew install uv`; the model downloads once, 3.6 GB).

Speech to text is Parakeet alone; a saved pick of Apple's engines opens on it.
The first Talk after launch may wait while the speech-to-text model (Parakeet, about 0.5 GB) downloads and loads.

## Claude, through your Claude plan

The picker has four Claude rows: **Claude Opus** and **Claude Haiku**, through agent-link, and **Claude Opus (direct)** and **Claude Haiku (direct)**, the fallback.
All four run the Claude Code you are signed in to on this Mac, so they draw on your Claude plan's limits, not a bill, and the app holds no key and never touches your sign-in.
They are for your own use only: that is what a plan's terms allow.

agent-link is a small daemon on the Mac (`agentlinkd`, from its own repository) that runs Claude Code for every app that asks, and reads the plan's limits as it goes.
The agent-link rows hand Voice's session to it; the direct rows start Claude Code from Voice itself, as before.
Both paths run the same Claude Code with the same flags, the same tool server and the same history rule, so a reply is the same on either.

1. Install Claude Code and sign in once: `claude` in a terminal, then check with `claude auth status`.
2. Install agent-link by [its set-up steps](https://github.com/revvu/agent-link/blob/0.1.0/README.md#set-up): `make install` in its repository copies `agentlinkd` and `agent-link` to `~/.local/bin` and starts the daemon at login. `agent-link accounts` should list `default` as ready.
3. Claude Opus (better) is where a fresh install starts; pick Claude Haiku (quicker) in the picker if you want the faster one, or a "(direct)" row to leave agent-link out.

In the picker a Claude row's cost reads "Your Claude plan" where other rows read "Free".
Two rows carry a grey line, "Recommended for conversation" (Gemma 4 E2B) and "Recommended for work (app tools)" (Claude Opus): the two picks in the models file's `recommended`.
They are labels only; the model is the row you pick, and Voice never changes it by itself.
While Claude Code cannot answer, the row reads "Needs setup" with one line saying what to do: "Install Claude Code", "Update Claude Code" (older than 2.1.322) or "Sign in to Claude Code".
An agent-link row also reads "Start agent-link" while nothing listens at agent-link's socket.
The picker checks that each time it opens, from Claude Code's version and sign-in, and for an agent-link row from agent-link's account list; it sends Claude nothing.

Voice starts one Claude Code session when you pick the row and keeps it running, so a reply starts in about a second; talking over a reply stops it and starts a fresh one at once.
Claude Code runs with every tool of its own switched off, no settings and no add-ons.
Beside an app (below) it gets exactly one tool, that app's `run_app`, from a small tool server in Voice's bundle (`voice-tools`), which answers each call by the same rules as for every model: the app's one command, an argument list, no shell, at most three runs a turn, no question; a destructive command the app's tool holds waits for one spoken yes for the whole batch ([the guide's "Commands that destroy something"](../docs/voice-layer-apps.md#commands-that-destroy-something)).

When Claude cannot answer you hear one line: "Install Claude Code.", "Update Claude Code." (older than 2.1.322), "Sign in to Claude Code.", "Start agent-link." (an agent-link row with no daemon running), "Claude's limit is reached." or "That didn't work."

Measured on the server on Dec 2, 2026, from when you stop talking to the first spoken word: plain talk about 1.5 to 1.6 s with Haiku and 2.1 to 2.4 s with Opus; a turn that runs the app's command 2.7 s (Haiku, `date`), 3.4 s (Opus, `date`) and 3.6 s (Haiku, `cal`, two runs).
The first turn beside an app is the slow one: it restarts Claude Code with that app's tool.

agent-link adds no time: on Dec 21, 2026, on an M1 Pro, voice-check ran ten spoken turns with Claude Haiku three times on each path, alternating, and the first spoken word came a median 0.79 s after you stop talking through agent-link and 0.86 s direct (paired by turn, agent-link a median 0.07 s sooner; the turn-to-turn spread is a few tenths of a second either way).
So the agent-link rows are where a fresh install starts, and the direct rows stay below them.
The figures are in `experiments/models.json`'s agent-link rows; the agent-link rows show the direct rows' measured first-word times.

## Codex, through your ChatGPT plan

The last two picker rows, **GPT-6.3-Astra (Codex)** and **GPT-6-Luna (Codex)**, run Codex through agent-link with the Codex sign-in on this Mac (`~/.codex`), so they draw on your ChatGPT plan's limits, not a bill; their cost reads "Your ChatGPT plan".
There is no direct Codex row: Codex runs only through agent-link.
A Codex session is the same as a Claude one: the same tool server (`voice-tools`), the same one `run_app` tool beside an app, the same history rule and the same records.

1. Install Codex and sign in once: `codex login`.
2. With agent-link installed (previous section), `agent-link accounts` should list `codex` as ready.
3. Pick a Codex row in the picker.

While Codex cannot answer, the row reads "Needs setup" with "Sign in to Codex", "Connect Codex in agent-link" (agent-link lists no `codex` account) or "Start agent-link".
When a Codex reply is cut off by the plan's limit you hear "Codex's limit is reached."

They are listed last because they measured slower and less sure with an app's tools than the Claude rows.
On Dec 22, 2026, on an M1 Pro, voice-check ran ten plain spoken turns on each: the first spoken word came a median 2.42 s after you stop talking with GPT-6.3-Astra and 1.15 s with GPT-6-Luna, against 0.79 s for Claude Haiku through agent-link.
On the 30 spoken requests of the tool-call set (`experiments/toolcalls`), run through Voice's own turn, GPT-6.3-Astra got 24 right and GPT-6-Luna 13, where Claude Opus gets 28 in Claude Code's.
The figures are in `experiments/models.json`'s Codex rows and `experiments/RESULTS.md`.

## Level 2: hands-free

1. Open the picker (the model name at the top) and pick **2 Hands-free** in the Level row. It starts listening at once, and keeps the level the next time it opens.
2. Talk, pausing as you normally would. When you go quiet it decides whether you have finished, answers, and listens again.
3. The button at the bottom pauses it: the microphone turns off and the label reads Paused. While it is thinking or speaking, the same button stops the reply first. Click again to listen.

While it thinks and speaks, and for 0.2 s after its voice ends, it ignores what the microphone hears, so it never answers itself.

How a turn ends, with two small models that run on the Mac:

- **Silero VAD** (6.3, MIT) hears, every 32 ms, whether you are speaking; a probability of 0.7 or more counts as speech, so a quiet voice still counts and a video playing in the room does not.
  Your turn starts after 0.3 s of speech.
- **Smart Turn** (v3.2, BSD-2-Clause, from Pipecat) is asked once, after 0.2 s of quiet, whether what you said so far sounds finished: a yes ends your turn there; otherwise it keeps listening, and talking again cancels the wait.
  After 4 s of quiet your turn ends anyway, long enough for a pause mid-thought.

These values are settled, by the Dec 4 bench on your own clips (`experiments/turn/RESULTS.md`, and `experiments/turn/app-check.md` for this app) and by your Dec 6 pick of a 4 s fallback, so there is no setting for them; the old `pauseSeconds` and `silenceFloorDB` settings are gone.
The same listener serves level 3's interruptions and the wake modes' segments.
Both models run through ONNX Runtime 1.32.0 (MIT), which `make` fetches with them, pinned by checksum, into `vendor/`; they are copied into Voice.app, and nothing downloads while it runs.

## Level 3: interrupt any time

1. Pick **3 Interrupt any time** in the picker's Level row. It listens at once, as at level 2, and turns on the Mac's echo cancellation as the microphone starts.
2. Ask for something long ("Tell me a long story about a lighthouse keeper"), then start talking over it. Once it has heard about 0.3 s of your voice it stops speaking and stops writing, and listens to what you say, first words included.
3. What it had already said stays in the conversation, followed by "…", so the model knows it was cut off. Interrupt it while it is still thinking and your earlier question stays with no answer.

**Try it with headphones first, then through the speakers.**
Through the speakers, the Mac's echo cancellation (Apple's voice processing) has to remove its own voice from what the microphone hears.
Whether it does that well enough on your laptop was not tested: the build server's microphone is off (its lid is closed), so its check pushed recorded speech in after the microphone.
If it interrupts itself through the speakers (it stops mid-reply with nobody talking), try, in order:

- headphones, which always work;
- a lower volume;
- a longer trigger, the voice it must hear before it stops, in seconds (quit and reopen Voice after): `defaults write com.revvu.Voice interruptSeconds 0.5`, and `defaults delete com.revvu.Voice interruptSeconds` to return to 0.3 s.

If echo cancellation cannot turn on for your microphone, level 3 uses the raw microphone and needs headphones on that Mac; Console shows "Voice: echo cancellation did not turn on" with the reason.

## Prototype: wake by name

A prototype to try, off unless you turn it on: at level 2, say an app's name to talk to it, with no hotkey.
The microphone stays on; a sentence that opens with an app's name ("Kestrel, add milk") goes to that app, as calling an app by name does at level 1, and your turn ends when you go quiet.
Anything else it hears is written down on the Mac to check for a name, then dropped: nothing is remembered, and no model is asked.
The window says the setting is on: the label under the pause button reads "Hands-free · wakes on a name".
When a stretch of speech with words is dropped, "Last turn didn't wake Voice" shows under the model button until you next start speaking, change the level or pause; noise with no words shows nothing, and "Heron isn't open." stays spoken only.
Each turn needs the name; there is no follow-up window.

```sh
defaults write com.revvu.Voice wakeMode name
```

Then quit and reopen Voice and pick **2 Hands-free**; the app you name must be open and have its file (see below).
`defaults delete com.revvu.Voice wakeMode` turns it off; levels 1 and 3 ignore it.
Console shows one line per stretch of speech, never your words: `Voice: wake named com.example.kestrel 2.1s decided 0.09s` or `Voice: wake dropped 1.4s decided 0.08s`.
A removal held for your yes can't be confirmed in this mode, as "Kestrel, yes" is not a plain yes.
How others solve this, and why it works this way: [experiments/wake/README.md](../experiments/wake/README.md); the clip run: [experiments/wake/RESULTS.md](../experiments/wake/RESULTS.md).

## Prototype: Jev decides, with no name

The same prototype's second setting, also off unless you turn it on: at level 2 a turn that opens with an open app's name goes to that app, as in the name setting, and Jev decides whether any other turn is said to Voice.
Jev is TypeSafe AI's fast, cheap decision model.
Each stretch of speech is written down on the Mac as before.
If it opens with an open app's name, that app takes it and becomes the app in front, with no call.
Otherwise its text, never the audio, goes to TypeSafe's API with two questions; a "said to Voice?" score of 0.56 or more makes it a turn with your words unchanged, in the app Jev names, else in the app in front.
A turn Jev sends to an app makes it the app you are talking to, as naming it does, so a follow-up that names no app stays with it; the latest of naming an app, Jev picking one and bringing one to the front wins.
Anything else is dropped as in the name setting, and so is any call that fails or takes over 2 s.
The window shows it as the name setting does, with the label "Hands-free · wakes when spoken to" and the same "Last turn didn't wake Voice" line after a drop.
While this setting is on, the text of everything the microphone hears in the room that names no app goes to TypeSafe.

```sh
defaults write com.revvu.Voice wakeMode jev
```

Then quit and reopen Voice and pick **2 Hands-free**.
It reads your TypeSafe key from the login Keychain (service `Voice`, account `typesafe`); the first call may ask whether Voice may use it: Always Allow.
With no key, a turn that names an app still works; the first one that names none hears "No TypeSafe key.", and later ones are dropped.
`defaults write com.revvu.Voice wakeMode name` switches back to names; `defaults delete com.revvu.Voice wakeMode` turns both off.
`defaults write com.revvu.Voice jevThreshold 0.6` asks for a higher "said to Voice?" score (default 0.56, raised from 0.5 after one remark to someone else scored 0.55 on your clips); it gates only that answer.
Console shows one line per call, never your words or the key: `Voice: jev addressed 0.93 app com.example.kestrel 0.97 HTTP 200 0.094s tokens 439/66 jev-1.14.0`, then the wake line, which says how the turn found its app: `Voice: wake named com.example.brindle via jev 2.1s decided 0.40s` (`via name`, `via jev` or `via front`).

The two questions, in one call (tuned on the clips in [experiments/wake/RESULTS.md](../experiments/wake/RESULTS.md)):

- a yes-or-no question: "Is this a request to a voice assistant, asking it to act or answer now?"
- a choice: "Which app is this said to, to have it do something?", with one option per open app with a config (its name and its tools' about lines, cut to 300 characters) and "None of these apps: not said to an app, or none of them can do it".

A turn needs the yes-or-no answer at 0.56 or more; the choice only picks the app, and "none" is the app in front.
The rule is the one [experiments/turn/wake.py](../experiments/turn/wake.py) scored on your clips; [experiments/turn/app-wake.md](../experiments/turn/app-wake.md) is the app's own run of it.

## Dictation

Tap **Control-Option-D** in any app, speak, and tap again: your words are typed where the cursor is, exactly as transcribed on the Mac, with no model reading them and nothing spoken back.
While you speak the pill under the menu bar says "Dictation" beside the listening shape, and while the words are written it holds the thinking shape; the window never comes forward, so the cursor stays where it was.
Typing into another app needs one permission the rest of Voice does not: the first dictation makes the Mac ask to let Voice control your computer, and you tick Voice under System Settings, Privacy & Security, Accessibility, the list that lets an app send keystrokes to another app.
Voice only sends keystrokes with it; it never reads the field, the app or the screen.
Until you tick it nothing is lost: the words go to the clipboard, replacing what you had copied, the pill says "Copied · allow typing in Settings" for three seconds, and you paste them yourself.
The tick stays across `make install` when the app is signed with your Apple Development identity; an ad hoc build is a new app to the Mac each time, so it asks again.
The conversation's key, Control-Option-V, still needs no permission.
One recording runs at a time: the dictation key starts only while the conversation is at rest, so at levels 2 and 3 pause it first, and the conversation's key and Talk button do nothing while you dictate.
Dictation uses the Parakeet speech model with OpenSuperWhisper's two steps around it (a quiet take is lifted, then a little silence is added at both ends); it loads in the background at launch, about 440 MB of memory when the conversation uses another speech-to-text, none extra when it uses Parakeet.
The key is one constant in `Sources/Voice/VoiceApp.swift`.

## Put it on an app

Voice Layer can talk to any app that has a command-line tool: in that app, tap **Control-Option-V**, say something, and tap again to send it.
The model runs the app's tool and answers from what it printed.
One Voice keeps running for every app; putting voice on an app is adding that app's one file to a folder.

### The hotkey

- One tap listens, the next tap sends. There is no press-and-hold.
- It works while another app is in front and needs no Accessibility permission.
- It is level 1's Talk button from anywhere: while Voice thinks or speaks, a tap stops the reply.
- An app is talked to at level 1 only. At level 2 or 3 a tap ends what is running, switches to level 1 and starts listening; levels 2 and 3 themselves are the plain conversation.
- The window floats above the app you are in and never takes its place in front, so the app stays the one you are talking to. Clicking Talk in the window does the same as the hotkey.
- Under the model's name the window names the app the next turn talks to, the active app, by its file's `name`; with no file there is no line.
- To keep it always running, add Voice in System Settings, General, Login Items. Closing the window leaves Voice running; a tap, or a click on its Dock icon, brings the window back.

### The menu bar

Voice also sits in the menu bar: its icon is a solid dot at rest, a small dot in a thin ring while it listens, a small faint dot while it thinks, and a larger dot in a thick ring while it speaks.
Click it for the menu: the active app, the one a tap would talk to now ("Attached to Brindle", or "No app attached" with no file, and always at levels 2 and 3), the models with your one pick checked and the two recommended rows labelled, then Open Window and Quit Voice.
Picking a model there is the same pick as in the window's picker; a row that needs setup or a key is grey, and is set up in the window.
From the tap that starts listening until the reply starts speaking, a small white pill floats under the menu bar, centred on the screen the pointer is on, whether the window is open or not: the listening shape, then the thinking one, and after it the active app's name (the shape alone for the plain conversation).
It never takes focus and clicks pass through it.

### Calling an app by name

The active app is the app the next turn talks to, and it changes for two reasons only: you bring an app to the front, or you start a turn with the name of an open app that has a file ("Brindle, plan my day"); whichever happened last wins.
The name is the file's `name`, said first, in any case; the longest name wins, so "Brindle Desktop" is not "Brindle", and the turn goes to that app with your words unchanged, in its own conversation.
Saying a name does not bring the app to the front, and it stays the active app until another app comes to the front or you name another; to get back, say the first app's name or click it.
If the named app is not open Voice says "Brindle isn't open." and nothing else changes; two files with the same name are never called by name, and Console names both.
Levels 2 and 3 ignore names. Console logs each change as "Voice: active app" with the app and `(front)`, `(name)` or `(start)`.

### The folder

Each app has its own file, named by the app's bundle identifier:

```text
~/.config/voice-layer/apps/<bundle identifier>.json
```

Find an app's identifier with `osascript -e 'id of app "Finder"'` (it prints `com.apple.finder`).
When a turn starts, Voice reads the active app's file afresh, so a new or changed file works on the next tap, with nothing to restart.

- A file is there: that turn can run the app's tool.
- No file: the plain conversation, with the model you picked.
- A broken file: the plain conversation, and Console shows "Voice: active app" with the app, then "refused:" and the field at fault.

Every turn's start logs that one line: the active app, then its file's `name`, `none`, or the refusal.
Every turn, in any app or none, uses the model you picked; an app's file names only its tool.

### One conversation per app

Each running app with a file has its own instance: its own conversation, which starts fresh when the app launches and ends when it quits, so talking to Calendar never wipes what you said to Brindle.
The hotkey, the microphone, the menu bar and the model you picked stay one, shared; picking another model starts every instance fresh, and so does changing an app's file or its VOICE.md (for that app).
Each app's tool runs in its working folder, `~/.config/voice-layer/apps/<bundle identifier>/`, beside its file (a linked file's folder stays here too); Voice makes it and never deletes it, so notes the tool leaves there outlive the instance.
Console shows `Voice: instance started <bundle identifier> (<reason>)` and `Voice: instance ended <bundle identifier> (<reason>)`.
With Claude, each instance keeps its own Claude Code running beside the plain one; an idle one holds about 240 to 300 MB of memory (three measured at 242, 246 and 297 MB after 30 seconds idle), so three apps open beside the plain conversation take about a gigabyte.

### Each app's own voice

Each place speaks in its own voice, so you can tell by ear which app is talking: every app with a file has one, and so does the plain conversation (an app whose file sets `"voice": false` shows its replies instead, below).
The first time Voice Layer needs an app's voice it picks one at random among the picker's voices no other place uses (when every voice is taken, among the least used), and every reply from that app is spoken in it; Console shows `Voice: voice picked <bundle identifier> <voice identifier>`.
To change it, open the picker while the app is the one Voice Layer talks to: the section reads "Voice for" and the app's name, and with no app, and at levels 2 and 3, it reads "Voice" and sets the plain conversation's.
A voice another place uses is grey, with that place's name under it, and cannot be picked; free it by changing the other place's voice first.
The voices are kept on this Mac, in Voice's preferences: the apps' under `appVoices`, by bundle identifier, and the plain conversation's under `voice`, the voice you had picked before apps had their own, which no app is given.
A voice survives quitting the app or Voice, a model change and a change to the app's file, and is picked again only if it is no longer a row of the picker's list; nothing is written to an app's file or its folder.

The Voice section lists Ava (Premium), when installed, the one Mac voice offered, then six open voices that FluidAudio runs on the Mac, lightest model first, each row naming its model: Paradee's Heart and Puck, Supertonic-3's Female 1, Male 1 and Male 3, and Chatterbox Nano's one voice, as in "Supertonic-3 · Male 1 (male)".
The list lives in `Sources/VoiceAudio/SpeechOut.swift` (`pickerRows`) and `Sources/VoiceAudio/FluidVoices.swift`.
Picking any row while Voice is at rest plays a short line in that voice, "Hi, I'm" and its name; a pick while it listens sets the voice with no line.
The automatic pick chooses among every row, open voices included, so a new app gets a voice of its own.
Its model loads in about a second when a place holding one of its voices needs it, and is let go when no place holds its voices; a reply that starts before the load is done is spoken in the Mac's default voice.

### The file

What the file holds, what the model can reach through it and how to shape an app's tools for voice is in one place: [docs/voice-layer-apps.md](../docs/voice-layer-apps.md).

Three samples: `samples/date/voice-layer.json` runs `/bin/date`, `samples/cal/voice-layer.json` runs `/usr/bin/cal`, and `samples/clock/voice-layer.json` names both, so the model picks one per call.
Copy one to try it, for example on TextEdit: `cp samples/date/voice-layer.json ~/.config/voice-layer/apps/com.apple.TextEdit.json`.

A model that sends the whole command as one string ("list --date 2026-12-03") has it split the way a shell splits a command line, quotes keeping a phrase together; no shell runs and nothing is expanded, and two or more strings run as given.

An app's tools run only with a model that can call tools: Gemma 4 E2B did not in the tool-call build, so pick Claude (recommended for work) in the picker for an app.

### An app with its voice off

A version 3 file with `"voice": false` (the guide's [config file](../docs/voice-layer-apps.md#the-config-file)) has that app's replies shown, not spoken: the words appear in the menu bar pill under the app's name (board V27) and in the window under the shape, and stay 8 seconds after the reply ends or until the next turn starts.

### Attach an app: its own button, Voice's ears

An app can run its own takes through Voice: `voice listen --app NAME` reads start, stop, toggle and quit on stdin and prints scratch-ear's JSON lines, with the take's words only in the final line after stop; with `--live` the words also come while the person talks, and `--boost FILE` rescores them against the app's word list.
The pill shows the take's waveform and the app's name while it records (board V25), unless the app draws the waveform itself (`--levels`, or `VoiceWaveform` from the `VoiceLayerKit` library, board V26).
The lines, the command and the library are in [the guide's "Attach an app"](../docs/voice-layer-apps.md#attach-an-app-its-own-button-voices-ears).

### Try it without the microphone

From the repo root, with the model's server running (`uv run mlx_lm.server --model mlx-community/gemma-4-e4b-it-4bit --port 8080` in `experiments/`), the date sample copied to TextEdit's file as above, and one recording, `say -o ask.aiff "What day of the week is it today?"`:

```sh
app/.build/Voice.app/Contents/MacOS/voice-check --model mlx-community/gemma-4-e4b-it-4bit --app com.apple.TextEdit --audio ask.aiff
```

`--app` stands in for the app in front and runs the same lookup as the app.
`--model` stands in for your pick in the picker and may name any row of `experiments/models.json`: E4B here, a measured row that calls tools and runs on the same MLX server, since the model voice-check runs when none is named (Gemma 4 E2B) does not call tools.
It runs `/bin/date +%A` and says the weekday, with no question.

With Claude the same check needs no model server, only Claude Code signed in: `--model claude-haiku-5-5`.
A Claude turn's calls run inside Claude Code, against Voice's tool server, and are read back from its log at the end of the turn, so the line's `tool_calls` lists them too (without their output); `--claude-dir DIR` keeps each session's folder under DIR, where `tools.jsonl` lists every call of the app's tools (the tool's name, its arguments, its outcome and, when held, its line) and `<session>.stream.jsonl` is everything Claude Code printed (its first line lists its tools: only `mcp__voice__run_app`).
Through agent-link (`--model agent-link/claude-haiku-5-5`, or a Codex row such as `agent-link/codex/gpt-6-luna`, with agentlinkd running) the folder holds the same `tools.jsonl`, and `<session>.events.jsonl` beside it is every event agentlinkd sent for the session; `AGENT_LINK_HOME=DIR` points voice-check at a daemon started on a scratch folder.

The wake mode runs the same way at level 2: `--converse FILE… --level 2 --wake name --apps-folder DIR --running BUNDLE_ID` speaks the files hands-free, marks BUNDLE_ID as open, and logs each file as `named`, `not_open` or `dropped` (a dropped one with no `transcript`); `--wake jev` asks Jev instead, live with the Keychain's key, and adds each call's line as `jev_line` (`--jev-threshold` overrides 0.56).
`--front BUNDLE_ID` puts that app in front when the run starts, as the app is told when Voice starts, so a turn that names no app goes to it; each named or not-open file's `route` says how it found its app (`name`, `jev`, `front` or `not_open`).
The clip run on your own clips is `experiments/turn/shipped.sh jev-front`, scored by `uv run --project experiments/turn python experiments/turn/app_wake.py`; `experiments/wake/run.sh` is the earlier run on spoken clips (`WAKE=jev` for Jev's).

## voice-serve: text in and out, for another device

An optional, separate install, not part of `make install`: [docs/voice-serve.md](../docs/voice-serve.md).

## Build and test

```sh
make app       # .build/Voice.app, signed with your Apple Development identity if you have one, else ad hoc
make install   # make app, then copy to ~/Applications and open, and put the voice command in ~/.local/bin
make cli-install      # only the voice command, in ~/.local/bin (BIN=DIR for another folder)
make test      # the test suite (Swift Testing under the Command Line Tools)
```

## How it is put together

[docs/architecture.md](../docs/architecture.md) is the map: a turn from end to end, and which folder and file holds what.

## voice-check, the test harness

`Sources/voice-check` runs the app's own parts from a terminal, most of them with a recording in place of the microphone, and is never a flag of the app.
Run it inside the bundle so the bundle's permissions and resources apply:

- `.build/Voice.app/Contents/MacOS/voice-check --audio a.aiff b.aiff [--model ID] [--stt ID] [--stop-after S]` runs one turn per file, sharing memory, and prints one JSON line per turn with the transcript, the reply and the times from the end of the audio to the final text, the first token, the first sentence and the first spoken word.
  With `--app BUNDLE_ID` each turn looks that app's file up in `~/.config/voice-layer/apps`, as the app does for the app in front, and each line adds `lookup` (the line the app logs) and `host_app`; `--host-app FILE` attaches a file directly, without the lookup. With an app, each line adds its `tool_calls` (the tool's name, the arguments, its outcome: ran, limited, held or confirmed, the exit status, the output and its length, the run's seconds) and, from the end of the audio, `direct_s` to the answer's first word, split into `tool_run_s` and `second_pass_s`. A file `--host-app` refuses stops it with the reason; one `--app` finds broken is the plain conversation, as in the app. Both go with `--audio` only: an app is talked to at level 1.
- `voice-check --converse prompt.aiff --level 3 --barge barge.aiff@1.0` runs level 3: it speaks the prompt hands-free, then speaks the barge file over the reply 1.0 s after the voice starts, mixed into the frame sink after the microphone, as if you talked over it. One JSON line: the interrupted reply as remembered, the stream's cancel, pieces and sentences after it, the barge turn's transcript and reply, and the stop latency from the barge's first frame (and from its speech starting) to the voice's last rendered sample.
- `voice-check --probe-voice-processing` tries to turn on echo cancellation as level 3 does, and reports it. On a Mac that never answered the microphone prompt it waits on that prompt, so run it under a timeout: `perl -e 'alarm 60; exec @ARGV' voice-check --probe-voice-processing`.
- `voice-check --converse a.aiff b.aiff c.aiff --level 2 [--pause S]` runs level 2 hands-free: it plays each file into the frame sink at real-time pace, with silence between, starting the next file 0.5 s after the voice stops; the detector, not a click, ends each turn. One JSON line per turn: the true and detected start and end of speech, the transcript, the reply and the wait from the true end to the first spoken word.
- `voice-check --script FILE [--apps-folder DIR]` runs apps launching, turns and quits through the same instances and active-app rule as the app, one step per line: `launch BUNDLE_ID`, `turn BUNDLE_ID AUDIO` (that app comes to the front, then you talk), `talk AUDIO` (you talk, nothing comes to the front) and `quit BUNDLE_ID`. Each turn's JSON line has the `instance` it ran in, the `active_app` after it, its `route` (`name`, `active` or `not_open`), its `model_calls` and its `voice_id`, the identifier of the voice the reply was spoken in. The apps' voices are picked as in the app, in voice-check's own preferences (`com.revvu.Voice.voice-check`), cleared at every start.
- `.build/Voice.app/Contents/MacOS/voice-check --speak-voices DIR [--voice-model MODEL]` speaks each FluidAudio voice on the list (or one model's) through the app's speaker: per model one JSON line with its load seconds and a one-sentence reply's seconds to its first buffer, then per voice a fixed sentence and its preview line, each recorded from the output's mixer into a WAV in `DIR`, with its duration and peak.
- `voice-check --device-switch [--original FILE]` switches the speakers' sample rate (48 kHz to 44.1 kHz, or to 48 kHz) while the voice plays and again while it is idle, through the app's own engine, never touching the microphone, then switches it back. One JSON line per run: per sentence, the voice's buffers with sound and whether it finished within 10 s, the notifications, the restarts and each restart's time from the notification. It records the original rate in `FILE` (default `original-output.json`) and restores it on exit, Ctrl-C and SIGTERM; `voice-check --restore-output FILE` restores it after a run killed midway.
- `voice-check --render STATE out.png` renders the window (idle, attached, listening, thinking, speaking, hands-free) the picker (`picker`, `picker-recommendations` for the taller board with the recommended lines, or `picker-voices` for the Voice section of a sample app with two voices held elsewhere), the menu bar icon (`menubar-icon`) or the pill (`pill`, or `pill-active-app` for the pill naming the active app) at 2x, at the board's size from `../design/boards.json`; `--drawn-level` overrides the drawn input or voice level, and `--level N` shows Level N chosen in the picker.
- `voice-check --serve SOCKET --clips FILE… [--serve-for S] [--say-record DIR] [--apps-folder DIR]` serves the attach link on SOCKET with a file for a microphone: each take's start plays the next clip into the frame sink, so `VOICE_LAYER_SOCKET=SOCKET voice listen --app NAME` gets the real lines, Parakeet included (and `--live`'s streaming words; `../experiments/live/measure.py` measures them this way). `voice say --app NAME` speaks in the voice of the app named NAME in DIR's configs, as the app routes it, and `--say-record` records each into a WAV. Lines on its stdin press the app's own controls, `press` (the window's button), `hotkey` and `dictate`, with listeners that hear nothing, and log whether each acted. It logs one JSON line per event, and on stopping whether anything is left at SOCKET.
- `voice-check --audio a.aiff --host-app FILE --scripted-reply TEXT` runs a turn whose model replies TEXT and calls nothing (`"model": "scripted"`): with a version 3 file whose `voice` is false, the line's `shown_reply` holds the reply and its `voice` counts show nothing spoken or played.
- `voice-check --render pill-attached|waveform-embedded|reply-text|text-input|text-input-in-app out.png` renders boards V25, V26, V27, V29 (without its mode C) and V30 (long text in its dark strip, in mode C's place); `--reply TEXT` draws another reply in V27, and its whole window text goes to `out-full.png`.
- `voice-check --render pill-dictation out.png` renders the dictation pill's three strips (dictating, writing, no permission), and `voice-check --dictate FILE…` writes each audio file down the way the dictation key does (Parakeet with the two edge steps, no microphone, nothing typed), one JSON line per file.

The screens follow the boards in `../design/` (exported from Paper). Level 3 has no board of its own: it is V5, and its interruption is motion only (V0: Speaking cuts to Listening, easeOut 0.12 s).
