# design/: the Voice boards, exported from Paper

This folder is a snapshot of the boards of the Paper file "Voice": the seven on its Ready page, V0 to V6, taken on Nov 27, 2026, V7 and V13, taken on Dec 2, 2026, and V17, V8 to V11 and V14 to V16, taken on Dec 3, 2026.
V7, V13 and V17 are approved and still sit on their Option pages, "Voice · Attached app (Option, Dec 2)", "Voice · Claude rows (Option, Dec 2)" and "Voice · Picker recommendations (Option, Dec 2)"; moving them to the Ready page is the author's.
V8 to V11 are approved and still sit on their Option page, "Voice · Menu bar (Option, Dec 2)"; moving them to the Ready page is the author's.
V14 to V16 are approved (the author, Dec 3) and still sit on their Option page, "Voice · Active app and voices (Option, Dec 2)"; moving them to the Ready page is the author's.
V18 and V19, taken on Dec 4, 2026, are approved (the author, Dec 4) and still sit on their Option page, "Voice · Dictation (Option, Dec 3)"; moving them to the Ready page is the author's.
V20, the app icon, taken on Dec 5, 2026, sits on its own Ready page, "Voice · App icon (Ready, Dec 5)"; it was drawn and built without an approval stop, by the author's word of Dec 5, and moving it to Live is the author's.
V21 to V23, the wake signs, sit on their Option page, "Voice · Wake signs (Option, Dec 7)", drawn by an agent and built without an approval stop under the author's word of Dec 10; their PNGs are Paper's 2x exports of Dec 7 (task voice-wake-boards), and their JSX and styles are not here yet: on Dec 10 the Paper connection this build ran on was refused them ("Edit access is required to use MCP for this file"), and V22 and V23 are V5 and V7 value for value apart from the label and the drop line (see What each board shows).
V25 to V27, attaching an app, with their notes board V24, sit on their Option page, "Voice · Attach an app (Option, Dec 20)", drawn by an agent for the attach build that the plan approved with "Approve and build"; their PNGs are Paper's 2x exports of Dec 20 and their JSX is here, without styles, as V21 to V23 have none.
V29 and V30, the text input modes, taken on Dec 24, 2026, sit on their Option page, "Voice · Text input modes (Option, Dec 24)"; the author picked modes A (voice only), B (tucked text) and D (long text) on Dec 24, and C (short text) is not going forward. Their JSX is here, without styles. There is no V28.
The builds check against it without calling Paper.
It is a snapshot: when a board changes in Paper, re-export that board here (PNG, JSX, styles and its `boards.json` entry).
The notes boards V8, V14, V18, V20-notes, V21 and V24 have no exports and no `boards.json` entry here; what this page copies or sums up from them is the record.
Paper stays the source of truth.

Brindle, the example app on several boards, is a made-up name; those boards' exports here were changed to show it.

## What is here

- `boards.json`: the font, and one entry per board (state, levels, drawn level, size and PNG).
- `boards/<stem>.png`: each whole board at 2x, from Paper's export.
  The PNGs are tagged Display P3, so read colours from the styles, never from pixels.
- `jsx/<stem>.jsx`: Paper's `get_jsx` of the board, with inline styles and no node ids.
- `styles/<stem>.json`: Paper's `get_computed_styles` of the board and every descendant, keyed by the node's path of layer names from the board, for example `v1-idle/controls/talk-button/talk-label`.
  An SVG's inner shapes have no computed styles; their geometry and fill are in the JSX.

| Board | Name | State | Levels | Drawn level or phase | Size (points) | PNG |
|---|---|---|---|---|---|---|
| V0 | Notes | `notes` | 1, 2, 3 | – | 1240 × 1874 | [`boards/v0-notes.png`](boards/v0-notes.png) |
| V1 | Idle, level 1 | `idle` | 1 | – | 420 × 560 | [`boards/v1-idle.png`](boards/v1-idle.png) |
| V2 | Listening, level 1 | `listening` | 1 | 0.6 | 420 × 560 | [`boards/v2-listening.png`](boards/v2-listening.png) |
| V3 | Thinking | `thinking` | 1, 2, 3 | 0 | 420 × 560 | [`boards/v3-thinking.png`](boards/v3-thinking.png) |
| V4 | Speaking | `speaking` | 1, 2, 3 | 0.5 | 420 × 560 | [`boards/v4-speaking.png`](boards/v4-speaking.png) |
| V5 | Hands-free, levels 2 and 3 | `hands-free` | 2, 3 | 0.6 | 420 × 560 | [`boards/v5-hands-free.png`](boards/v5-hands-free.png) |
| V6 | Picker | `picker` | 1, 2, 3 | – | 420 × 720 | [`boards/v6-picker.png`](boards/v6-picker.png) |
| V7 | Idle, attached | `attached` | 1 | – | 420 × 560 | [`boards/v7-idle-attached.png`](boards/v7-idle-attached.png) |
| V13 | Picker, Claude rows | `picker-claude` | 1, 2, 3 | – | 420 × 870 | [`boards/v13-picker-claude.png`](boards/v13-picker-claude.png) |
| V17 | Picker, recommendations | `picker-recommendations` | 1, 2, 3 | – | 420 × 906 | [`boards/v17-picker-recommendations.png`](boards/v17-picker-recommendations.png) |
| V9 | Menu bar icon | `menubar-icon` | 1 | – | 520 × 200 | [`boards/v9-menubar-icon.png`](boards/v9-menubar-icon.png) |
| V10 | Menu | `menu` | 1 | – | 440 × 296 | [`boards/v10-menu.png`](boards/v10-menu.png) |
| V11 | Listening pill | `pill` | 1 | 0.6 | 800 × 200 | [`boards/v11-pill.png`](boards/v11-pill.png) |
| V15 | Pill, active app | `pill-active-app` | 1 | 0.6 | 800 × 624 | [`boards/v15-pill-active-app.png`](boards/v15-pill-active-app.png) |
| V16 | Picker, voice per app | `picker-voices` | 1, 2, 3 | – | 420 × 778 | [`boards/v16-picker-voices.png`](boards/v16-picker-voices.png) |
| V19 | Pill, dictation | `pill-dictation` | 1, 2, 3 | 0.6 | 800 × 624 | [`boards/v19-pill-dictation.png`](boards/v19-pill-dictation.png) |
| V20 | App icon | `app-icon` | 1, 2, 3 | – | 1024 × 1024 | [`boards/v20-app-icon.png`](boards/v20-app-icon.png) |
| V22 | Hands-free, wake on | `hands-free-wake` | 2 | 0.6 | 420 × 560 | [`boards/v22-hands-free-wake.png`](boards/v22-hands-free-wake.png) |
| V23 | Hands-free, turn dropped | `hands-free-dropped` | 2 | 0.6 | 420 × 560 | [`boards/v23-hands-free-dropped.png`](boards/v23-hands-free-dropped.png) |
| V25 | Pill, attached app listening | `pill-attached` | 1 | 0.6 | 800 × 836 | [`boards/v25-pill-attached.png`](boards/v25-pill-attached.png) |
| V26 | Waveform, embedded in an app | `waveform-embedded` | 1 | 0.6 | 800 × 408 | [`boards/v26-waveform-embedded.png`](boards/v26-waveform-embedded.png) |
| V27 | Reply as text, voice off | `reply-text` | 1 | – | 800 × 824 | [`boards/v27-reply-text.png`](boards/v27-reply-text.png) |
| V29 | Text input modes | `text-input` | 1 | – | 1280 × 975 | [`boards/v29-text-input-modes.png`](boards/v29-text-input-modes.png) |
| V30 | Text input in an app's own panel | `text-input-in-app` | 1 | – | 800 × 468 | [`boards/v30-text-input-in-app.png`](boards/v30-text-input-in-app.png) |

## What each board shows

- **V0 · Notes.** The notes for the builds: design brief, motion, what each level builds, the picker's field sources, fixed wording, details not drawn.
- **V1 · Idle, level 1.** The window at rest: a still ink core, a cobalt Talk button, the model control at the top.
- **V2 · Listening, level 1.** Listening after the click: cobalt core and halo at level 0.6; the button reads Stop.
- **V3 · Thinking.** Thinking: the core at phase 0 of its calm cycle (96 across, ink at 35%); the button reads Stop and ends the reply.
- **V4 · Speaking.** Speaking: ink core and halo at level 0.5; the button reads Stop.
- **V5 · Hands-free, levels 2 and 3.** Hands-free: no Talk button; the shape listening at level 0.6, a pause button and a quiet Hands-free label.
- **V6 · Picker.** The picker popover's content: Level, Model (five rows covering chosen, ready, needs setup, needs a key), the OpenRouter key field, Speech to text, Voice.
- **V7 · Idle, attached.** V1 with one quiet line under the model control naming the app Voice talks to; "Brindle" is sample data.

- **V13 · Picker, Claude rows.** V6 with two rows at the end of the Model section: Claude Opus, ready, and Claude Haiku, needing setup; their cost reads "Your Claude plan".
- **V17 · Picker, recommendations.** V13 with one grey line on two rows: "Recommended for conversation" on a ready sample row and "Recommended for work (app tools)" on Claude Opus.
- **V8 · Menu bar notes.** The notes for V9 to V11: the author's answers and what each settles, the defaults prep picked, where each text comes from, behaviour not drawn, sizes.
- **V9 · Menu bar icon.** The menu bar icon in its four states (at rest, listening, thinking, speaking) on a light bar and a dark bar, in a 16 box; the state names under them are board-only labels.
- **V10 · Menu.** The icon's menu, open under an at-rest icon: "Attached to Brindle", a Model heading over five sample model rows (one checked, two carrying a recommendation, three needing setup or a key drawn disabled), then Open Window and Quit Voice.
- **V11 · Listening pill.** The pill while it listens: a white capsule centred 8 under the menu bar holding the listening shape at level 0.6, with the listening icon in the bar; "Default" is a board-only label.
- **V14 · Active app notes.** The notes for V15 and V16: the author's words and what each settles, the two defaults, what the active app is, when the pill shows, the picker's Voice section, where each text comes from.
- **V15 · Pill, active app.** The pill in three strips: listening with "Brindle"; thinking with "Calendar" after he said its name, holding the thinking core 10.29 across; and plain conversation listening with no name, which is V11 unchanged. The strip labels are board-only.
- **V16 · Picker, voice per app.** V6 with its Voice section changed: the heading names the app whose voice it sets ("Voice for Brindle"), the chosen voice, two voices drawn disabled with the place that holds each under the name ("Calendar", "Plain conversation"), and a free voice. The names and voices are sample data.
- **V18 · Dictation notes.** The notes for V19: the author's words and what each settles, the four defaults (the key, the word in the pill, the clipboard without the typing permission, one recording at a time), when the pill shows, the menu bar icon, the fixed wording, how long the permission message stays.
- **V19 · Pill, dictation.** The pill in three strips: dictating, the listening shape at level 0.6 with "Dictation"; writing, the thinking core with "Dictation"; and no permission, the message "Copied · allow typing in Settings" alone with the icon at rest. The strip labels are board-only.
- **V20 · App icon.** Voice's icon in Finder, Spotlight and the Dock: five cobalt bars with round ends, a waveform, on a full white square that the Mac cuts to its own rounded square.
- **V21 · Wake sign notes.** The spec for V22 and V23: the Dec 7 finding, four defaults with reasons and alternatives, when each sign shows, the fixed wording ("Hands-free · wakes on a name", "Hands-free · wakes when spoken to", "Last turn didn't wake Voice"), and that the wake mode has no control.
- **V22 · Hands-free, wake on.** V5 with its label naming the wake mode name: "Hands-free · wakes on a name", in V5's label style.
- **V23 · Hands-free, turn dropped.** V22 with V7's app-line under the model control saying "Last turn didn't wake Voice", in V7's style; it shows from a dropped segment with words until the next segment's speech starts, the level changes or Voice pauses.
- **V24 · Attach notes.** The spec for V25 to V27: an app attaches through the `voice` command and names its own talk input (Voice knows no controller); the pill's waveform, nine cobalt bars 2 wide and 2 apart in the shape's 20-point slot, newest on the right, 3 tall at silence and 16 at full, with the app's name after it from a take's start to its final line, then the thinking shape with the name; with `--levels` the app draws the waveform and the pill stays hidden while the menu bar icon still listens; the embeddable view's parameters; a voice-off reply's pill and window text, which stay 8 seconds after the turn or until the next tap.
- **V25 · Pill, attached app listening.** The pill in four strips, the app's name "Kestrel": a take recording while he speaks, the waveform's bars up to 16 tall; the same while he is quiet, every bar 3 tall; an app drawing its own waveform, no pill and the listening icon in the bar; and the take being written down after the second tap, the thinking core with the name and the thinking icon. The strip labels are board-only.
- **V26 · Waveform, embedded in an app.** The waveform view inside two sample apps' own panels, in each app's colour and size: what `VoiceWaveform(levels:color:bars:barWidth:spacing:)` draws. The sample apps are board-only.
- **V27 · Reply as text, voice off.** A voice-off app's reply: the reply pill under the menu bar, the app's name in grey 12/16 over the words in ink 13/18, at most 480 wide and three lines, padded 8 and 14, corners 16; and the window at rest with the reply's words centred under the shape, 13/18 ink, 340 wide, two lines, 316 below the window's top.
- **V29 · Text input modes.** The pill an app places (`VoicePill`), a row per mode and a column each for mic off, typing and listening: A voice only, B tucked text, C short text (not built) and D long text. Its caption gives tucked's pill as 78 wide; the layers draw 80 with the border, which the build follows.
- **V30 · Text input in an app's own panel.** The pill in a dark app's and a light app's colours, and the one 20-point button slot: mic while the field is empty, send arrow once it holds words, keyboard while listening. The apps and the words are board-only.

The same control keeps the layer name `talk-button` on V1 to V4; only its label and colours change between Talk and Stop.
No board but V27 shows reply text, and none a transcript or a per-reply timing.

## The attached app's line

Copied from V7 · Notes, the note board beside V7 on its page.

```text
The line: One quiet line, 6 points under the model control: 13/16 regular, text grey #6B6B6B, centred. It adds no control and moves nothing: V7 is V1 with this line.
Where its text comes from: The name field of the app's config file, the same name it says in "Run Brindle …?". "Brindle" here is sample data.
When it shows: From the tap that starts a turn in an app with a file, until a turn starts in another app. It shows the same way on V1 to V4 (idle, listening, thinking, speaking). No app means no line: the window is V1 to V4 as drawn on the Ready page. Levels 2 and 3 (V5) talk to no app and never show it.
Not drawn: The window is now a panel that floats above the app in front and never takes its place there. That changes nothing you can see, so no board draws it.
```

On V7 the model control sits in a 30-high `header` frame, and the line is placed absolutely 36 below the header's top, so the stage and the controls stay where V1 draws them.

## The Claude rows

Copied from V13 · Notes, the note board beside V13 on its page; each entry is its heading, a colon, then its text.

```text
The two rows: V13 is V6 with two rows added at the end of the Model section, in V6's row shape. Every other row and label is V6's, with one change: Mistral Small 3 is no longer the last row, so it gains the hairline under it. The chosen row stays V6's. Claude Opus is drawn ready; Claude Haiku is drawn in V6's "Needs setup" state, so both states are on the board.
Where each text comes from:
"Claude Opus", "Claude Haiku": the row's name in the models file.
"Hosted": the row's where field, as for every hosted row.
"First word in about 1.0 s" and "0.7 s": the row's first_word_s, 0.98 and 0.66, to one decimal.
"Your Claude plan": fixed wording, new.
"Needs setup": V6's state label. "Sign in to Claude Code": fixed wording, new.
Quality dots: the rows' quality is null, drawn as five empty dots (#D9D9D9). V6 draws no null quality; this is what the app draws for one.
"Your Claude plan": It stands where the cost stands, and replaces "Free" only for the rows that run through Claude Code. Every other row keeps V6's cost wording.
The three setup lines: Under "Needs setup" a Claude row shows one of three lines, fixed wording: "Install Claude Code" when it is not on the Mac, "Update Claude Code" when it is too old, "Sign in to Claude Code" when it is signed out. The board draws the third. A Claude row through agent-link adds a fourth, "Start agent-link", when agent-link's daemon is not running; no board draws it. A Codex row (through agent-link only) shows "Start agent-link", "Connect Codex in agent-link" or "Sign in to Codex"; no board draws them.
No key: A Claude row never reads "Needs a key" and has no key section: choosing one shows no key field. The key section on this board belongs to the chosen row, Llama 3.3 70B, as on V6.
```

V13's height fits its content, 870 points; Paper reports no fixed height for it, so 870 is the 2x export's 1740 pixels halved.
`voice-check --render picker` still clips to V6's 420 × 720; the Claude rows are in its `-full.png`, the whole picker on the bundled models file.

## The recommended lines

Copied from V17 · Notes, the note board beside V17 on its page; each entry is its heading, a colon, then its text.

```text
The two labels: V17 is V13 with one line added to two rows, under the facts line: "Recommended for conversation" on a ready sample row, and "Recommended for work (app tools)" on Claude Opus. Nothing else on the board changes. The wording, size and grey are the menu's labels on V10: 12/16 regular, text grey #6B6B6B, the same style as the facts line.
Where each label comes from:
"Recommended for conversation": the row the models file names as recommended for conversation.
"Recommended for work (app tools)": the row the models file names as recommended for work.
Both are the author's picks, Dec 2: Gemma for conversation, Claude for work. In the models file today they are Gemma 4 E2B and Claude Opus.
The rows here are samples, V13's rows unchanged, so the conversation label sits on a sample row.
Order in a row: name and dots, facts, the label, then "Needs setup" or "Needs a key" with its line.
A model holding both shows both lines, conversation first.
Labels only: A label never changes the chosen row, and nothing in Voice switches model by itself. He still picks one model, for every app.
Not in the picker: The tool score behind the work pick is not shown here. It lives in the ranking, beside each model's talk rating and first word.
Everything else: Every row, state, dot and section is V13's as drawn. The board's height fits its content: two more lines than V13.
```

V17's height fits its content, 906 points, the 2x export's 1812 pixels halved.
Its JSX and styles here are V13's with the two label nodes added (`model-row-1-recommended`, `model-row-6-recommended`), their values from Paper's `get_jsx` and `get_computed_styles` of V17; V17's `get_jsx` was read against the result.
`voice-check --render picker-recommendations` draws the picker at V17's size on the bundled models file, whose rows are not the board's samples: Gemma 4 E2B carries the conversation line, and Claude Opus, far down the real list, carries the work line in the render's `-full.png`.
When the author moves V17 to the Ready page it replaces V6: the `picker-recommendations` state merges back into `picker`.

## The menu bar

V8 to V11 are approved and still sit on their Option page, "Voice · Menu bar (Option, Dec 2)".
V8's own summary line still calls them options and names V11B; that line predates the approval, and V11B, the pill with the app's name, is not approved and is not in this folder.
Copied from V8 · Menu bar notes, every entry on the board; each is its heading, a colon, then its text, and an entry with no heading of its own is its text alone.

```text
Voice Layer in the menu bar: Notes for boards V9 to V11B: the menu bar icon, its menu, and a pill while it listens. These are options, not approved; nothing is built until the author approves.

The author's answers, and what each settles
"Can we have it built in to the menu bar?": Voice Layer gets a menu bar icon and menu.
"Icon changes state": The icon differs for at rest, listening, thinking and speaking.
"keep the window app": The window stays as it is, model picker included.
"add a pill": A small pill floats under the menu bar while it listens.
"Model picker and attached app both in the menu": The menu names the app it is attached to and holds the model picker.
"it's not the app that picks, it's the user": One global model setting, never per app. The menu and the window's picker (V6) are two views of it.
"just recommendations in the picker, I'll still choose": Two model rows carry a quiet trailing mark, one recommended for conversation (no app tools) and one recommended for work (app tools). He still picks one model.

Defaults prep picked
Not the author's answers. Each is a default he can change.
The pill: Drawn two ways to pick from: the listening shape alone (V11, default), or with the attached app's name (V11B, alternative).
The icon: One colour, as Mac menu bar icons are: it follows a light or dark menu bar. Its shape changes per state. V9 draws it on both a light and a dark bar.
The menu: A standard Mac menu, with Open Window and Quit Voice as plain items.
Level: It stays in the window's picker, not the menu, since the hotkey always talks at level 1.
When the pill shows: Whenever it listens, window open or not.

Where each text comes from
The app's name: The name field in the app's config file, as V7's line reads it. "Brindle" is sample data.
Model names and row states: As V6: the name is the models file's name, and the row states are the app's. The model names are V6's samples, in V6's order, with V6's states. Only the chosen row differs: V10 checks Apple Intelligence, a ready model, where V6's sample checks Llama 3.3 70B.
The recommendation marks: From the models file, set from the tool-call eval's results. Which rows carry them on V10 is sample data.
Fixed wording the build copies: Attached to, No app attached, Model, Recommended for conversation, Recommended for work (app tools), Needs setup, Needs a key, Open Window, Quit Voice.
No app attached: The menu's first row reads this when the app in front has no config file. Not drawn.
Board-only labels, never built: At rest, Listening, Thinking, Speaking, Default, Alternative.

Behaviour not drawn
The pill appears when listening starts and goes when it ends.
The pill is a non-activating panel that never takes focus, as the window is.
The pill sits centred under the menu bar. V11 and V11B draw a bar with no notch. On a Mac with a notch, centred puts the pill directly under the notch.
The icon follows the window's state cycle: Idle (at rest), Listening, Thinking, Speaking, then back to Idle.
The hotkey is level 1: tap to talk, and tap again to send.
Level stays in the window's picker.
The model is one global setting. The menu and V6 both show it and set it.
A recommendation is only a label. The check mark is the one global choice and is separate from the marks: a row can carry both, as V10's first model row does. The app never switches model by mode.
V6, the window's picker, does not draw the recommendation marks: this page does not change V6.
A menu row that needs setup or a key is disabled, and is set up in the window's picker. V10's chosen row is a ready model, so its check mark and name are drawn in ink.
The menu is the system's own menu, so its font, sizes and dark look are the system's and differ from the board as expected.
The icon is a template (one-colour) image. No state uses a second colour: the core's size and opacity and the ring tell the four apart.

Sizes, in points
The icon, in a 16 box: At rest: a solid core 10 across. Listening: a core 6 across, and a ring 14 across and 1.5 thick. Thinking: a core 6 across at 35% opacity. Speaking: a core 8 across, and a ring 16 across and 2.5 thick.
The pill: A capsule 32 tall, 8 under the menu bar: white, a 1 hairline border, a soft shadow. Inside, the window's listening shape at level 0.6, scaled down: cobalt core 12 across, halo 20 across at 14% opacity. V11B adds the app's name at 13/16 in ink.
The bars: 28 tall. Their fills stand in for the system's menu bar, which the build does not draw.
```

V8 and V10 fit their content, and their page is not Paper's active page, so Paper reports no measured height for them: V8's 1424 and V10's 296 are the 2x exports' 2848 and 592 pixels halved.
Their widths, 1040 and 440, and V9's 520 × 200 and V11's 800 × 200 are Paper's own values, and the exports' pixels halved agree with them.
V10 has two sibling layers named `separator`; in `styles/v10-menu.json` the second is keyed `separator#2`.
For these four boards the styles files keep the fill and stroke colours Paper reports for an SVG's inner shapes; their geometry is in the JSX.

## The active app

V15 replaces V11 as the pill's board (V11 stays as the record of the shape alone), and V11B, the earlier pill with the app's name, was never approved.
Copied from V14 · Active app notes, every entry on the board; each is its heading, a colon, then its text, and an entry with no heading of its own is its text alone.

```text
The active app, and each app's voice: Notes for boards V15 and V16: the pill naming the app Voice Layer is talking to, and the picker's Voice section for that app. These are options, not approved; nothing is built until the author approves.

The author's words, and what each settles
"the active app changes for exactly two reasons, he brings an app to the front or he says an app's name ("Brindle, plan my day"); whichever happened last wins": Two ways to switch, and the later one wins.
"the listening pill changes to show the active app once its name is recognised": The pill carries the active app's name, so V15 starts from V11B, the pill with a name.
"each app has a different configured voice to it by default": One voice per app.
"there's a recommended voice that gets randomly picked, but we can also change it, but it would be different than the other voices": Setup picks a voice at random from those no other place uses, and he can change it in the picker.
"just by hearing the voice, I can start associating it with apps": Why two places never share a voice.
"yes, plain conversation joins the per-app voice scheme with its own voice": Settled with him on Dec 2 (his answer: "defaults on all four"). Plain conversation has its own voice, which no app is given.

Two defaults, his to change
Not the author's words. Each is a default he can change on these boards.
Default: the pill stays up through thinking.: While he talks it names the app in front; when he stops it switches to the app he named; it hides when the reply starts speaking. Why: his words become text only after he stops, so a pill shown only while listening (the rule approved with V11) could never show the name he just said. Alternative: keep it listening-only and show the spoken name nowhere.
Default: a voice in use cannot be picked.: A voice another app or plain conversation speaks in is greyed out, with that place's name under it. Why: each voice should differ from the others so he can tell apps apart by ear, and one rule then covers both the random pick at setup and his own pick. Alternative: let him pick a voice in use, marked with its owner's name.

What the active app is
Whichever happened last.: Bringing an app with a config file to the front, or a turn whose words begin with the name of a running app that has a config file ("Calendar, what's on today?").
Plain conversation.: An app in front with no config file, and nothing named: Voice Layer talks to no app, and the pill shows the shape with no name (strip 3).

When the pill shows
The rule.: From the tap that starts listening until the reply starts speaking, at every level. Hidden at rest and while speaking. It names the active app, and switches the moment a spoken name is recognised.
The pill is a non-activating panel that never takes focus, as V8 says.
Why strip 2 draws the switch at thinking.: With today's speech to text the words are known only once he stops talking, so the name is recognised at the start of thinking. Showing the name while he is still talking is not in this round.
The three strips of V15.: 1: listening, Brindle in front, as V11B draws it. 2: thinking, after he said "Calendar, …": the menu bar icon is V9's thinking shape and the pill holds the thinking core. 3: plain conversation, listening: V11, unchanged.
The thinking core in the pill.: V3's core (96 across, ink #111111 at 35%) scaled by 12/112, as the pill scales the listening shape: about 10.3 across. It sits centred in the same 20 slot as the listening shape, so the name does not move when the state changes. The pill's width follows its name.

The picker's Voice section
Whose voice it sets.: The active app's, the app V7's line names. Its heading reads "Voice for" and the app's name, in the section-heading style (12/16 semibold, uppercase, tracking 0.06em), so it renders "VOICE FOR BRINDLE". With no active app it reads "Voice", as V6 does, and sets plain conversation's voice.
One place, one voice.: A voice another app or plain conversation uses is shown disabled, with that place's name as quiet text. At setup each new app gets a random free voice. With none free, setup reuses the least-used voice.
Plain conversation has its own voice,: which no app is given (settled by the author, Dec 2).
How a disabled row is drawn.: The name in the picker's disabled grey #B0B0B0 (V0's level that is not built yet), the radio ring in empty-dot grey #D9D9D9, and it does not respond to clicks. The owner's name is 12/16 in text grey #6B6B6B, the style of V10's recommendation labels. The column is 180 wide, so "Plain conversation" does not fit after a name: both owner names sit on a second line under the voice's name.
V16 is V6 with only its Voice section changed: the heading, two disabled rows and a fourth row. V6 itself is untouched.

Where each text comes from
The app's name: (in the pill, in the heading, under a voice in use). The name field in that app's config file, as V7's line reads it.
No name on strip 3.: Plain conversation: there is no app to name.
The shapes.: The window's turn state: listening or thinking.
Voice names.: The Mac's installed voices, read by the app as on V6, with "(Premium)" or "(Enhanced)" by quality.
Which rows are disabled, and the owner under each.: The app's record of which place speaks in which voice. Where that record is kept is the build's choice.
Fixed wording the build copies.: New: Voice for, Plain conversation (under a voice). Kept from V6: Voice, and the rest of the picker.
Board-only labels, never built.: Listening · Brindle in front, Thinking · you said "Calendar, …", Plain conversation (under strip 3). They keep V11B's label style (12/16 semibold, uppercase), so V15 renders them in capitals.
Sample data.: Brindle, Calendar, Ava, Zoe, Samantha and Daniel are samples.
```

V14's summary line still calls them options; that line predates the approval.
V14 and V15 fit their content: their heights, 1614 and 624, are the 2x exports' 3228 and 1248 pixels halved.
Their widths, 1040 and 800, are Paper's own values.
V15's three strips each have layers named `menu-bar` and `app-area` under their own strip frame, so the style paths are unique.
`voice-check --render pill-active-app` draws the three strips with the build's pill and the board's sample names.

## Each app's voice

V16 is V6 with only its Voice section changed; V14's notes above, under "The picker's Voice section" and "Where each text comes from", are its notes.
V16 fits its content: its height, 778, is the 2x export's 1556 pixels halved.
Its JSX and styles here are V6's with the Voice section replaced, the section's values from Paper's `get_jsx` and `get_computed_styles` of V16, and every text on the board checked against Paper's tree.
Where each text in the section comes from in the build:

| Text on the board | Source |
|---|
| "Voice for" | Fixed wording; with no active app the heading reads "Voice", as on V6. |
| "Brindle" (heading) | The active app's `name` in its config file: the app the next turn talks to. |
| "Ava (Premium)", "Zoe (Enhanced)", "Samantha", "Daniel" | The Mac's installed voices, each with "(Premium)" or "(Enhanced)" by its quality. |
| The chosen radio | The voice kept for the active place (the app, or the plain conversation). |
| A disabled row | A voice another place holds. |
| "Calendar" (under a voice) | The `name` in the config file of the app that holds the voice. |
| "Plain conversation" (under a voice) | Fixed wording: the plain conversation holds the voice. |

`voice-check --render picker-voices` draws the picker with the Voice section in the board's arrangement on this Mac's voices: the first chosen for the sample app "date", the second held by the sample app "cal", the third by the plain conversation.
The Model section above it is the bundled models file's, so the section sits lower than on the board; the render's `-full.png` holds it, and the check crops the section from both.

## Dictation

V19 is a copy of V15 with the app's name replaced by the word "Dictation", and a third strip that holds the permission message alone.
Copied from V18 · Dictation notes, every entry on the board; each is its heading, a colon, then its text, and an entry with no heading of its own is its text alone.

```text
Dictation: what the pill shows: Notes for board V19: the pill while the author dictates. Dictation is a tap, speech, a tap, and his words typed where the cursor is, with no model reply; it is not a conversation turn. These are options, not approved; nothing is built until the author approves.

The author's words, and what each settles
"a dictation-only hotkey that types speech into the focused field, possibly with a larger speech-to-text model (the one OpenSuperWhisper uses); build it if the experiment shows quality comparable to OpenSuperWhisper": His Dec 2 verdict, as recorded in the vision sitting. Dictation gets a key of its own and types where the cursor is. The experiment came out in its favour, so it is built.
"A press is the input: tap to talk, tap again to send, no press and hold.": His approved vision. Dictation is a tap to start and a tap to type, never a held key.
"Dictation, speech typed into whatever field is focused, gets its own hotkey once experiments show it matches OpenSuperWhisper": His approved vision. A second key beside the conversation's; the same vision's "one hotkey" is read with this line.
"Screens are drawn in Paper first and built to match.": His approved vision. Why these boards come before any build.

Four defaults, his to change
Not the author's words. Each is a default he can change on these boards.
Default: its own key, Control-Option-D. Tap to start, tap again to type.: Why: his vision gives dictation "its own hotkey" and says "tap to talk, tap again to send, no press and hold"; D for dictate sits beside the conversation's Control-Option-V. Alternative: any other key he names.
Default: the pill says "Dictation" where it would name the app.: It holds the listening shape while he speaks and the thinking shape while his words become text, then hides once they are typed. Why: one place to look, and the word tells dictation from a conversation, whose pill names the app. Alternative: the shape alone, telling them apart only by the key he pressed.
Default: without the typing permission, his words go to the clipboard,: and the pill says so for a moment. The typing permission is the one tick under Privacy & Security, Accessibility that lets an app send keystrokes to another app. Why: dictated words are never lost; a visible gap beats a silent failure. Cost: whatever he had copied is replaced. Alternative: drop the words and only show the message.
Default: one microphone, one recording at a time.: The dictation key starts only while the conversation is at rest, and nothing starts a conversation turn while he dictates. Why: two recordings on one microphone would silently lose one. He still sees why a tap did nothing, because the conversation's own pill is up then. Cost: in hands-free (levels 2 and 3) the conversation is almost always waiting for speech, so he pauses it before dictating. Alternative: a dictation tap pauses a hands-free wait by itself.

When the pill shows
The rule.: From the tap that starts dictation until the words are typed (or copied), at every level. Hidden the rest of the time.
The pill is a non-activating panel that never takes focus, as V8 says, so the cursor stays in the field he is dictating into. Dictation never shows the window.
The three strips of V19.: 1: dictating, from the first tap, the listening shape and "Dictation". 2: writing, from the second tap until the words are typed, the thinking core and "Dictation". 3: no permission, the message alone, shown instead of typing.
Drawn on V15, the approved pill.: V19 is a copy of V15: same capsule, same 20 slot for the shape, same place and style for the name (13/16, ink). The listening shape is V11's at level 0.6 and the thinking core is V15's (about 10.3 across, ink at 35%), both unchanged, so the word does not move between strips 1 and 2. V15 itself is untouched.

The menu bar icon during dictation
No new shape.: V9's listening shape while he speaks, V9's thinking shape while his words become text, and V9's at-rest shape once they are typed or copied, so it is at rest while the permission message shows.

Fixed wording the build copies
Dictation: In the pill's name slot, strips 1 and 2.
Copied · allow typing in Settings: The permission message, strip 3: 33 characters, one line. It is in the name's text style (13/16, ink) with no shape beside it, because nothing is being heard or written; the capsule keeps its height and has 14 of padding on each side, the name's own right padding.
The key changes only in code.: Control-Option-D is one constant in AppDelegate. There is no recorder and no settings screen for it.
Board-only labels, never built.: Dictating, Writing, No permission. They keep V15's label style and place (12/16 semibold, uppercase, at the foot of each strip), so V19 renders them in capitals.
No sample data.: Every text on V19 is fixed wording or a board-only label; the build supplies no data to it.

How long the permission message stays
Default: 3 seconds, then the pill hides.: It replaces the writing strip the moment the words are copied. His to change, like the four defaults.

Nothing else to show
No model reply.: Dictation types his words exactly as transcribed on the Mac. No model reads them and nothing is spoken back, so there is no reply, no speaking state and no transcript to draw.
```

V18's summary line still calls them options; that line predates the approval.
V18 and V19 fit their content: their heights, 1374 and 624, are the 2x exports' 2748 and 1248 pixels halved.
Their widths, 1040 and 800, are Paper's own values.
V19 kept the layer names of the V15 strips it was copied from, so its third strip, the permission message, is keyed `strip-3-plain-conversation` in `styles/v19-pill-dictation.json`, with its icon's layers named `SVG` and `Circle` and its text `Permission message`.
V18's layers carry Paper's automatic names, a text layer's first twenty characters and an ellipsis, and its styles are keyed by them.
`voice-check --render pill-dictation` draws the three strips with the build's pill and the build's own wording.

## The app icon

V20 is on its own Ready page, "Voice · App icon (Ready, Dec 5)", drawn and built without an approval stop by the author's word of Dec 5: "No need to give me a few options. Go ahead and build."
Its notes board on that page is "V20-notes".
Copied from V20-notes, every entry on the board; each is its heading, a colon, then its text, and an entry with no heading of its own is its text alone.

```text
The app icon: a waveform: Notes for board V20: Voice's icon in Finder, Spotlight and the Dock. Drawn and built without an approval stop, on the author's word of Dec 5: "No need to give me a few options. Go ahead and build." The menu bar icon (V9) stays as it is.

The safe area
A full square, and the Mac rounds it. The board is 1024 × 1024, white to every edge, with no corners and no shadow of its own. macOS 26 shrinks the whole square to about 824 across, cuts its corners round, and adds a soft shadow.
The waveform sits in the centre 656 × 656, 184 in from every edge. Only the corners are cut away, and the bars stay well clear of them.

Two colours, both Voice's own
White #FFFFFF, the square. The canvas of V1 · Idle and V2 · Listening.
Cobalt #1F4FFF, the bars. The Talk button on V1 · Idle and the listening core on V2 · Listening.
Nothing else. Flat fills, no gradient, no halo, no ink. Cobalt bars on white is the default and it holds at 32, so the reverse (white bars on cobalt) is not drawn.

Why the bars are what they are
Five bars, the same either side of the middle. Each is 80 wide with fully round ends, 64 apart. Their heights are 288, 512, 656, 512 and 288.
Sized for the Dock's small icon. At 32 across, the Mac draws the square about 26 across. Each bar is then 2 pixels wide and each gap a little over 1.5, so the five stay five.
One drawing for every size. No second, simpler board for 16 and 32.

How it reaches the app
The board's export is the icon's one source. Its PNG at 1x is app/Icon/AppIcon.png in revvu/voice-layer. "make app" scales it to the sizes the Mac uses, 32 to 1024 pixels, and packs them into the app's icon file with Apple's sips and iconutil.
A change starts here. Change the board, export it again, replace that one file.

Not drawn
No text, no microphone, and none of the menu bar icon's shapes. The rounded corners and the shadow are the Mac's, added when it draws the icon.
```

Two files, two jobs: `boards/v20-app-icon.png` is the board at 2x, 2048 × 2048 and tagged Display P3 like every PNG here, the reference a review reads; `app/Icon/AppIcon.png` is the same board's 1x export, 1024 × 1024, converted from Display P3 to sRGB with `sips -m`, the build's input, where the bars read exactly #1F4FFF.
The board's `levels` are all three because the icon is the app's, not a state's; no `voice-check --render` draws it.
The Mac draws the whole board shrunk to about 80% inside its rounded square (measured on macOS 26.5.2: the 656-wide waveform comes out 528 wide in a 1024 render), so nothing but the corners is lost.
The icon file holds eight images, 32 to 1024 pixels: the 16 and 32 pixel images at 1x are left out, because `iconutil` stores those two in an older format that this macOS reads back with a yellow strip along the bottom of a square that is opaque to its edges; `app/Makefile` says so at the rule.
Paper's `get_jsx` leaves out the board's row direction, the CSS default; in Paper the board is a row, centred both ways.

## Font

The boards are drawn in Inter, because Paper's environment has no SF Pro.
The build uses the macOS system font, so text rendering differs from the boards; sizes, weights and line heights are the boards'.

## Which level builds which board

Copied from V0.

```text
Level 1, click to talk: V1 Idle, V2 Listening, V3 Thinking, V4 Speaking and V6 Picker. Stop on V3 and V4 ends the reply and returns to Idle.
Level 2, hands-free: V5, and the picker's Level row with option 2 enabled. Thinking and speaking reuse V3 and V4 with V5's controls (the pause button and its label) in place of the Stop button.
Level 3, interrupt any time: no new board. Interruption is motion only, described under Motion; option 3 becomes enabled.
The state cycle: Idle, Listening, Thinking, Speaking, then back to Idle at level 1, or straight back to Listening at levels 2 and 3.
```

## Motion

V0's motion table, copied verbatim.

```text
The shape is two circles sharing one centre in the 280 × 280 stage: the core in front, the halo behind. One number, level, from 0 to 1, drives it: the microphone's input level while listening, the spoken voice's output level while speaking.

Shape per state (diameters in points)
Idle: core 112, ink. Halo 112, clear. Nothing moves.
Listening: core 112, cobalt. Halo 112 + 120 × level, cobalt at 14% opacity. Drawn at level 0.6: halo 184.
Thinking: core cycles 96 to 112 and back, ink at 35% opacity. Halo equals the core, clear. Each way is easeInOut, 0.8 s; the period is 1.6 s; repeatForever(autoreverses: true). Phase 0 is 96, as drawn.
Speaking: core 96 + 64 × level, ink. Halo is the core + 40, ink at 10% opacity. Drawn at level 0.5: core 128, halo 168.
A level change animates with easeOut, 0.12 s.

Transitions (colour, opacity and size together)
Idle to Listening, on Talk: easeOut, 0.2 s.
Listening to Thinking, on Stop at level 1, or when you stop talking at levels 2 and 3: easeInOut, 0.25 s.
Thinking to Speaking, when the first word is spoken: easeOut, 0.2 s.
Speaking to Idle at level 1, when the reply ends or on Stop: easeInOut, 0.3 s.
Thinking to Idle at level 1, on Stop: easeInOut, 0.3 s.
Speaking to Listening at levels 2 and 3, when the reply ends: easeInOut, 0.3 s.
Interruption, level 3 only: you start talking while it speaks, the voice stops and Speaking cuts to Listening: easeOut, 0.12 s.
Talk and Stop: the label swaps with no animation; the button's fill and border change with easeOut, 0.2 s.
Pause at levels 2 and 3: the shape goes to Idle with easeInOut, 0.3 s; the pause icon becomes a play icon and the label reads Paused. Clicking again returns to Listening.

Reduced motion
With Reduce Motion on, nothing changes size. Listening: halo fixed at 160, its opacity 0.06 + 0.16 × level. Speaking: core fixed at 112, halo fixed at 152, its opacity 0.04 + 0.12 × level. Thinking: core fixed at 104, its opacity cycles 0.25 to 0.45 and back with the same 1.6 s period. Every transition is a 0.2 s linear cross-fade.
```

## The picker: where each text comes from

Copied from V0.

```text
Presentation: a popover anchored to the model control, 420 wide, height fits its content. V6 draws the popover's content only. V6 is drawn with a hosted row chosen so the key field shows; V1 to V5 show another model's name in the control, which is data.

Where each text comes from (fields of the models file voice-experiments writes)
Name: name.
Where it runs: where. mac reads "On this Mac", hosted reads "Hosted".
First word: first_word_s, one decimal, "First word in about N s", or "First word not measured" when null.
Quality: quality, 1 to 5, as five dots, rounded to the nearest half. A half is a dot whose left half is ink.
Cost: cost_month_usd. "Free" at 0, else "about $N a month".
Download: download_gb as "N GB". Hidden when 0.
The facts line joins these with " · ", in this order: where, first word, cost, download.
Speech to text rows: stt[].name.
Voice rows: the Mac's installed voices, read by the app, Premium and Enhanced first.

Row state is the app's, not the file's
Chosen: the saved choice. Cobalt radio.
Ready: its runtime answers. Empty radio, no state line.
Needs setup: its runtime does not answer. "Needs setup", then one line from the runtime saying what to install (Ollama, llama.cpp, MLX, or Apple Intelligence turned off).
Needs a key: a hosted row with no key saved. "Needs a key". A chosen row can also need a key, as drawn.
The OpenRouter key section shows only while a hosted row is chosen. The field is a secure field; "Paste your key" is its placeholder.

Fixed wording the build copies: Talk, Stop, Hands-free, Paused, Level, Click to talk, Hands-free, Interrupt any time, Model, On this Mac, Hosted, Free, Needs setup, Needs a key, OpenRouter key, Paste your key, Speech to text, Voice.

Every figure and model name in V6 is invented for the drawing. voice-experiments measures the real ones at the same time; the build fills each row from its file.
```

## A level that is not built yet

```text
Its option stays in the Level row, with number and label in #B0B0B0, and does not respond to clicks. Below, as level 1 ships: options 2 and 3 disabled.
```

V0 draws the sample; its values are in `styles/v0-notes.json` under `sample-level-control`.

## Details not drawn

Copied from V0.

```text
Pause while Thinking or Speaking, levels 2 and 3: the reply ends, the voice stops, and the shape goes to Idle, the same way as from Listening.
Paused: V5 with the shape as V1 draws it, the pause icon replaced by a play icon of the same size and colour (the SF Symbols pause.fill and play.fill in the build), and the label reading Paused.
Half quality dot: a 6 point dot, left half ink #111111, right half #D9D9D9. No row draws one.
A row with first_word_s null reads "First word not measured" in place of "First word in about N s".
Once a key is saved, no row reads "Needs a key", and the key field shows the saved key as secure dots.
Fixed fragments beside the fixed wording: the Level numbers 1, 2 and 3, "First word in about", "First word not measured", "about $", "a month" and "GB".
Sizes and colours not listed in the brief: Talk and Stop are 76 across; the pause button is 44 across with a 14 point icon; the Level control uses 15/18 semibold numbers and 12/16 labels; the key placeholder is 13/16; the Hands-free label is 13/16 in text grey; a disabled option is #B0B0B0. Every exact value is in the exported styles.
```

## Design brief

Copied from V0.

```text
Mood: editorial. Pure white with one cobalt moment. Candidates were gallery, foggy, mineral, chalky and editorial.
Palette: ground #FFFFFF · ink #111111 (the app, text) · cobalt #1F4FFF (your voice, the chosen option, Talk) · text grey #6B6B6B · dark grey #4A4A4A · placeholder #8A8A8A · control fill #F4F4F4 · hairline #EEEEEE · ring #C4C4C4 · empty dot #D9D9D9.
Type: Inter on these boards, because Paper's environment has no SF Pro. The build uses the macOS system font, so text rendering differs from the boards. Sizes as size/line height: 15/20 semibold (Talk, Stop) · 14/18 semibold (model name) · 13/16 medium (model control) · 13/18 (speech and voice rows) · 12/16 (model facts and state lines) · 12/16 semibold uppercase, tracking 0.06em (section headings).
Spacing: window content 420 × 560 points, no title bar or window chrome drawn. Padding 16 top, 40 bottom, 20 sides. Model control at the top, a 280 × 280 stage in the middle, a 380 × 96 controls block at the bottom. Picker: 420 wide, height fits its content, padding 20, 24 between sections.
Appearance: light only.
```
