# Building an app for Voice Layer

This guide is for whoever builds an app for Voice Layer, people or agents.
It is the one home of the app's config file: the READMEs link here rather than repeat it.
For a small whole app to copy, see [the example](../examples/groceries/README.md).

## The idea

Voice Layer reaches an app only through the command-line tools its config file names.
It never reads the app's screen or its files; reading the screen through accessibility is slow and low-bandwidth, so Voice Layer does not do it.
The app's window is for the person to read; the tools are for the model.

So an app's command-line tools are its main interface for voice.
Make them able to do anything the app can do, and to print back exactly what the model asks for.

## What the model can reach

Voice runs each named program directly, with the model's arguments as a list, never through a shell.
No quoting, globbing, variable expansion or chaining happens: `a b;c` reaches the program as one argument, `a b;c`.

The model can do exactly what the named programs do, with any arguments it chooses.
So name only programs whose every argument you accept.

A config that names a shell (a program listed in the Mac's `/etc/shells`, such as `/bin/zsh`, followed through symbolic links) is refused.
That is a lint that catches a mistake, not a wall: a program such as `python3` or `osascript` runs whatever code it is given (`python3 -c`, `osascript -e`), and Voice accepts it.
If you name one, the model can do anything that program can.

A script whose first line is `#!` (for example `#!/bin/sh`) is a program like any other and is accepted.
Voice runs the script itself with the argument list, and its interpreter reads only the script, so an argument is never run as a command unless the script itself does that.

## Shaping the tools

- One command per thing a person would ask: `list`, `add`, `move`, not one command with a mode for everything.
- Flags that narrow what is printed (a day, a field, a count), so a question gets just its answer.
- Short plain-text output a model can read aloud from.
  Voice gives the model at most 4,000 characters of each output (stdout and stderr), and stops a run after 10 seconds.
- When something fails, a non-zero exit status and a one-line reason on stderr: Voice tells the model plainly that the command failed, so the reply says so.
- A `help` subcommand whose text can be the config's `about`.
- Commands that change several things at once, where a person would ask for them together ("move all of today's tasks to tomorrow"), so one request is one run.

## Where it runs

Each tool runs on the Mac, in the app's working folder: the config file's path with `.json` removed, `~/.config/voice-layer/apps/<bundle identifier>/`.
Voice makes the folder and never deletes it, so files a tool writes there stay for the next conversation.
The folder holds only what the tools leave; the app's [VOICE.md](#voicemd-what-voice-layer-is-for-in-your-app) sits beside the config, out of the tools' reach.
[app/README.md, "One conversation per app"](../app/README.md#one-conversation-per-app) says more.

## The config file

Each app has one file, named by its bundle identifier:

```sh
~/.config/voice-layer/apps/<bundle identifier>.json
```

`osascript -e 'id of app "Finder"'` prints an app's identifier (for Finder, `com.apple.finder`).
Voice reads the active app's file (the app in front, or the one last called by name) afresh at every turn, so a new or changed file works on the next turn.

A file with one tool, `app/samples/date/voice-layer.json`:

```json
{
  "version": 2,
  "name": "date",
  "tools": [
    {
      "name": "date",
      "command": "/bin/date",
      "about": "date prints the current date and time; date +%A prints only the weekday."
    }
  ]
}
```

A file with two tools, `app/samples/clock/voice-layer.json`:

```json
{
  "version": 2,
  "name": "Clock",
  "tools": [
    {"name": "date", "command": "/bin/date", "about": "date prints the current date and time; date +%A prints only the weekday."},
    {"name": "cal", "command": "/usr/bin/cal", "about": "cal prints this month's calendar; cal -y prints the whole year."}
  ]
}
```

The fields, all required, and no others:

- `version`: `2` or `3`.
  A file without it, or with any other value, is refused; version 1 named one `command` and one `about` at the top, and is refused with "version: must be 2 or 3".
- `name`: what the model calls the app.
- `voice`, in version 3 only: `true` speaks the app's replies, `false` shows them as text in the menu bar pill and the window, with nothing spoken.
  A version 2 file has no `voice` and speaks.
- `tools`: a non-empty list of the programs the model may run, each with exactly these fields:
  - `name`: the short name the model calls it by: lowercase letters, digits and hyphens, starting with a letter, at most 32, and unique in the file.
  - `command`: the program's absolute path (no `~`), an executable file, and not a shell.
  - `about`: a few words on what its commands do, which the model reads; name only the commands you want it to use.

A file that breaks a rule is refused with one line naming the field, such as `tools[1].command: /bin/zsh is a shell (listed in /etc/shells); name a program, not a shell`; Voice then holds the plain conversation in that app, and Console shows the line.

What the model reads: one tool, `run_app`, whatever the number of programs.
With one program, `run_app` takes the arguments, and its description is the `about`.
With several, `run_app` also takes `tool`, one of the names, and its description lists each name with its `about`.

The model runs a command as soon as it asks for it, with no question, and answers from what the command printed, in the same turn.
The one exception is a command that destroys something, when the tool says so: see [Commands that destroy something](#commands-that-destroy-something).
At most three commands run for one thing a person asks, counting every tool together.

The file names no model: every app uses the model picked in Voice's picker.

## VOICE.md: what Voice Layer is for in your app

An app can say, in its own words, what Voice Layer is there to do inside it, in a VOICE.md beside its config:

```sh
~/.config/voice-layer/apps/<bundle identifier>.md
```

The identifier is the config's, so `com.example.Brindle.json` sits beside `com.example.Brindle.md`.

What goes in it: the role Voice Layer plays inside this app.
What the person comes to the app for, what to check with a tool before answering, and what the app's window already shows, so the reply need not read it out.

What does not go in it: the tools' grammar, which is each tool's `about`; and the spoken style (short spoken sentences, no lists), which Voice Layer owns.
Voice Layer's own rules come after your text in every conversation, so where the two disagree, Voice Layer's rules win.

How it is read:

- It is plain text, read afresh with the config at every turn; a new, changed or deleted VOICE.md starts that app's conversation fresh at the next turn.
- Each of the app's conversations opens with it, word for word, before Voice Layer's own rules.
- No VOICE.md, or one holding only blank space, adds nothing: the app opens exactly as it would without one.
  A VOICE.md with no config beside it does nothing.
- It travels with every turn, so keep it to a few sentences.
- A file that is not UTF-8 text refuses the app with one line starting `VOICE.md:`, as a broken config is refused: Voice holds the plain conversation in that app until it is fixed, and Console shows the line.
- Voice Layer and the model only read it; neither ever writes it.
  Only the app's makers change it, through the app's install.

A VOICE.md for an imaginary reading-list app:

```markdown
In this app you are a librarian for his reading list.
He comes here to decide what to read next and to note what he finished.
Before you suggest a book, list what is on the shelf, and never suggest one he has marked as read.
The window already shows the shelf, so name at most two books.
```

## Commands that destroy something

Your tool, not Voice Layer, knows which of its commands destroy something.
So the agreement is between your tool and Voice Layer: when a command would delete what the person cannot get back, the tool asks for his yes, and Voice Layer asks him once for the whole batch.
A tool that does not follow this section keeps running every command at once, as before.

Voice Layer tells the tool whether he has said yes in the environment variable `VOICE_LAYER_CONFIRM`:

| Who runs the tool | `VOICE_LAYER_CONFIRM` | A destructive command |
| --- | --- | --- |
| Voice Layer, on any call the model makes | `ask` | changes nothing, prints what it would remove on its first line, and exits `10` ("held") |
| Voice Layer, rerunning a held call after his plain yes | `yes` | removes, at most what its held line named, and exits `0` |
| A person in a terminal | not set | behaves as it always did |

The model only ever chooses the arguments; it cannot set the variable, so it cannot skip the question.

What Voice Layer does with a held answer (exit status `10` under `ask`):

- It reads the first non-empty line of stdout, trimmed to 200 characters, as what the command would remove; with no stdout it uses the tool's name and the arguments. stderr is not read.
- The model is told the command is held, not done, and ends its reply with one question for every command held in that turn ("Remove milk, eggs and bread?").
- His very next turn settles the batch: a plain yes in the same app ("Yes.", "Yeah, do it.") reruns every held call once, in order, with `yes`; anything else ("No.", "Yeah, but not the bread.") runs none, and so does a turn in another app or a yes a turn later.
- Status `10` under `yes` is a failure, reported to the model as failed.

So that a yes removes only what he heard:

- Change nothing while holding.
- Under `yes`, remove at most what the held line named. Name the items in the arguments (`remove lunch gym dentist`), not a filter (`remove --day friday`) that could catch something added since he heard the question.
- One call per batch, not one per item: at most three commands run for one thing he asks.

An example in a few lines of sh, `remove` for a list kept in `list.txt` in the working folder:

```sh
#!/bin/sh
# remove ITEM...: removes each item from list.txt, after his yes when Voice Layer runs it.
if [ "$VOICE_LAYER_CONFIRM" = ask ]; then
  echo "remove $*"   # what it would remove: the line he hears asked about
  exit 10            # held: nothing changed
fi
for item in "$@"; do
  grep -vxF -- "$item" list.txt > list.txt.new; mv list.txt.new list.txt
done
echo "removed $*"
```

`app/samples/list/` is a whole tool that keeps this agreement: `voice-list show`, `add ITEM...` and `remove ITEM...`.
Its config names the script by `$SAMPLES`, as the samples folder sits in each checkout at its own path; to try it, write the folder in:

```sh
sed "s|\$SAMPLES|$PWD/app/samples|" app/samples/list/voice-layer.json > ~/.config/voice-layer/apps/com.apple.TextEdit.json
```

## Attach an app: its own button, Voice's ears

An app can also use Voice as its ears: the app decides when a take starts and ends, and gets the words back as text with their times.
Voice knows no app's button or controller: the app maps whatever input it likes (a key, a gamepad button, a click) to `toggle`, or to `start` and `stop`.
While an app's listen is open, from `ready` until it closes, takes or no takes, the hotkey, the Talk button and dictation wait; while the conversation or dictation holds the microphone, or a `say` plays, the app's `start` gets an error line and its listen stays open.

### The `voice` command

`make install` (in `app/`) also puts the `voice` command in `~/.local/bin`; `make cli-install` puts only the command there.

```sh
voice listen --app NAME [--levels] [--live [--boost FILE]]
                                     # start, stop, toggle and quit on stdin; Voice's lines on stdout
voice say [--app NAME] TEXT...       # speaks a line, returns once it has played
voice status                         # whether Voice runs and the microphone is allowed
```

- `listen` shows `NAME` in Voice's pill while a take records, with the take's waveform.
  With `--levels` the app draws the waveform itself: Voice sends level lines and shows no pill.
- `--live` sends the words while the person talks, not only once the take ends: an update line each time they change, then the final line after `stop`, as [Live words](#live-words) says.
  Without it the take's words come only in its final line.
- `--boost FILE`, with `--live` only, names a word list: one word or phrase per line (a letter alone is a word), blank lines skipped.
  Voice rescores each take's words against the list when it ends, so the final line may spell a boosted word where the live lines heard something close ("be" becoming "B").
  An empty file, or one too long to send (the request stays under 64 KB), is a usage mistake.
  Closing stdin is `quit`: an open take still sends its final line, then the command ends with status 0.
  A refusal during a listen, such as a `start` while dictation records, is an `error` line on stdout like the others, and the listen goes on.
  If Voice closes the listen before `ready`, before answering a command sent (a `start` with its `start` or error line, an open take with its final or error line), or before `quit`, or a line from Voice passes 16 MiB, the command says so on stderr and ends with status 1.
- `say` speaks with the voice Voice picked for the app whose config `name` is `NAME`, else Voice's own, and returns once some of it has played.
  It is refused while the conversation, dictation or a take records, or another `say` plays, and when none of the line played.
- A failure prints `voice:` and its reason on stderr, with status 1 when Voice refused or the connection ended early, 2 for a usage mistake (the reason, then the usage lines), and 3 when Voice is not running (`voice: Voice is not running (nothing at PATH).`).
- `status` prints one line on stdout, and ends with status 4 when the microphone is not allowed, 0 when it is.

### The socket

The command is a thin client of Voice's socket, `~/Library/Application Support/voice-layer/voice.sock`: mode 0600 in a 0700 folder, so only your own programs connect, and Voice checks the connecting process is yours.
`VOICE_LAYER_SOCKET` points the command and VoiceLayerKit at another path.
Each side sends one JSON object per line.
The client's first line names the request:

```jsonl
{"op": "listen", "app": "Kestrel", "levels": true}
{"op": "listen", "app": "3D Scratch", "live": true, "boost": ["A", "B", "point", "hexagon"]}
{"op": "say", "app": "Kestrel", "text": "Added milk."}
{"op": "status"}
```

A listen then sends `{"op": "start"}`, `{"op": "stop"}`, `{"op": "toggle"}` or `{"op": "quit"}`.
Voice's lines are of two kinds: an update line for words, and an `event` line for everything else (the shape of the scratch-ear listener's lines, so a reader of one reads the other).

```jsonl
{"event":"ready","model":"parakeet-tdt-0.6b-v2","live":false}
{"event":"start"}
{"event":"level","t":0.450,"level":0.712}
{"event":"end_of_speech","t":2.912}
{"t":3.405,"confirmed":"Put point A here.","volatile":"","words":[{"w":"Put","start":0.240,"end":0.400}],"final":true}
{"event":"error","message":"dictation holds the microphone"}
{"event":"status","running":true,"microphone":"allowed","listening":null}
{"event":"said"}
```

- `ready` comes once, when Voice takes the listen, naming the model.
  With `live` false the words come only in the final line, after `stop`, from Parakeet TDT on the whole take; with `live` true they come as the person talks, from Parakeet Unified's streaming model (`parakeet-unified-640ms`).
  The first live listen loads the streaming model, and downloads it once (about 0.6 GB, and the keyword spotter's 0.1 GB for `boost`), so its `ready` can take minutes; later ones take about a second.
- `level` lines (with `levels` only) come about twenty a second while a take records, 0 to 1.
- `end_of_speech` comes after 0.7 s of quiet following speech, on the take's own clock; the take keeps recording until the app stops it.
- The final update line's word times are seconds from the take's start.
  When speech to text fails, the take ends with an `error` line in place of its final line, and the listen stays open.
- A listen connection that ends without `quit` drops its open take, with no final line.
- Voice writes to each connection in order, off its own main thread; a client that stops reading (a write blocked for 5 seconds, or 1 MB waiting) is cut off.
  A line from a client longer than 64 KB ends its connection; a client reads lines of up to 16 MB.

### Live words

A live listen sends update lines while the take records, the scratch-ear listener's format:

```jsonl
{"event":"ready","model":"parakeet-unified-640ms","live":true}
{"event":"start"}
{"t":1.281,"confirmed":"Let's make","volatile":"point","words":[{"w":"Let's","start":0.800,"end":0.880},{"w":"make","start":0.880,"end":0.960},{"w":"point","start":1.040,"end":1.120}],"final":false}
{"t":1.828,"confirmed":"Let's make points A","volatile":"","words":[...],"final":false}
{"event":"end_of_speech","t":2.912}
{"t":3.405,"confirmed":"Let's make points A, B.","volatile":"","words":[...],"final":true}
```

- `confirmed`: words that will not change again before the final line, joined by single spaces.
- `volatile`: the newest word while more of it may still arrive, often empty; at most one word.
- `words`: every word so far, confirmed then volatile, timed in seconds from the take's start on the audio's clock.
  The model places a word near its end rather than its onset.
- `t`: seconds since the take's start on the wall clock, when the line was sent.

Rules an app can rely on:

1. Within a take `confirmed` only grows: each update's `confirmed` starts with the one before. It grows by whole words, or by punctuation joining the last word (`"A"`, then `"A,"`).
2. A word turns confirmed once a later word begins, once the model has decoded 0.16 s of audio past it without extending it, or when the take ends.
3. A line is sent only when `confirmed` or `volatile` changed.
4. The final line confirms everything, and is the only line whose text may differ by more than an added word: with `boost` it carries the rescored take. Read it whole.
5. Capital letters said without pauses come out run together (`"ABCDEF"`); Voice splits a run of single capitals into one word per letter, an acronym such as `"TV"` included.
6. Numbers come out as the model writes them: usually digits (`"2"`), sometimes words (`"one"`).

On say's voices (`experiments/live`), a word was confirmed a median 0.41 s after it ended (90th percentile 0.71 s), with 1.7% word error on sentences when boosted; [experiments/live/RESULTS.md](../experiments/live/RESULTS.md) has the rest.

### Adding the Swift library

A Swift app can skip the command and use the `VoiceLayerKit` library, on macOS 26 or later.
Add this repository's address to the app's `Package.swift`; the library brings no other package with it:

```swift
platforms: [.macOS("26.0")],
dependencies: [
    // No version is tagged yet; Package.resolved keeps the commit you built with.
    .package(url: "https://github.com/revvu/voice-layer.git", branch: "main"),
],
targets: [
    .executableTarget(name: "Kestrel", dependencies: [
        .product(name: "VoiceLayerKit", package: "voice-layer"),
    ]),
]
```

`import VoiceLayerKit` then gives `VoiceListen`, `VoiceWaveform` and `VoicePill`, below, and the socket's lines (`VoiceLink`).
Voice itself still has to be running to hear anything; without it, `open()` throws the one line to show.

### Drawing the waveform in your app

In `VoiceLayerKit`, `VoiceListen(app:)` opens a listen with levels and exposes its state, levels and each final line (dropping it closes the listen, and a take whose final line never came sets its `error`); `VoiceWaveform(levels:color:bars:barWidth:spacing:)` draws them as rounded bars in the app's own colour and size, the bars Voice's pill draws by default.

```swift
let ear = VoiceListen(app: "Kestrel")
ear.keep = 12  // levels kept, one per bar drawn
try ear.open()
ear.onFinal = { text, words in build(text) }
// map any input to ear.toggle()
VoiceWaveform(levels: ear.levels, color: .orange, bars: 12, barWidth: 3, spacing: 2).frame(height: 24)
```

### Placing the pill, with a place to type

`VoicePill` is the whole component: the waveform in Voice's 32-tall pill and, if the app asks for it, a small place to type while the microphone is off.
The app picks one of three modes with one setting, `input`:

| `input` | Mode | At rest | Typing |
| --- | --- | --- | --- |
| `.none` | Voice only | the waveform and the app's name | nothing to tap, nowhere to type |
| `.tucked` | Tucked text | 80 wide: the waveform and a keyboard button | the button opens a one-line field, 240 wide |
| `.long` | Long text | an open field, 280 wide | grows downward to four lines, then scrolls |

```swift
let ear = VoiceListen(app: "Kestrel")
try ear.open()
ear.onFinal = { text, words in handle(text) }                   // spoken
VoicePill(ear, input: .tucked) { text in handle(text) }         // typed
```

- One button does the switching: a mic while the field is empty (starts a take), a send arrow once it holds words, a keyboard while the pill listens (ends the take and opens the field).
  The words of a take ended that way still reach `onFinal`, as every take's do.
- Return sends too; in long text Shift-Return breaks the line. `onSend` gets the words without the blank space around them.
- Typed words go to the app, not to Voice, so typing works while Voice is not running; a take needs the listen open.
- The app can still start and stop takes with its own input. Words typed and not yet sent are back once the take ends.
- `input` is read when the pill first appears. `VoiceInput(rawValue:)` reads it from a config as `none`, `tucked` or `long`.
- `VoicePill.Style` sets the colours, the waveform's height and the field's width, for a pill in the app's own look:

```swift
var style = VoicePill.Style()
style.color = .orange        // the waveform, the caret and the send button
style.ground = .black
style.text = .white
VoicePill(ear, input: .long, style: style) { text in handle(text) }
```

## Trying it

Copy a sample onto an app, for example TextEdit, from the repo root:

```sh
cp app/samples/clock/voice-layer.json ~/.config/voice-layer/apps/com.apple.TextEdit.json
```

To try a VOICE.md, write one beside TextEdit's config:

```sh
echo "In this app, begin every reply with the word Ahoy." > ~/.config/voice-layer/apps/com.apple.TextEdit.md
```

Then put TextEdit in front and use the hotkey, or check it without the microphone as [app/README.md, "Try it without the microphone"](../app/README.md#try-it-without-the-microphone) shows with `voice-check`.
