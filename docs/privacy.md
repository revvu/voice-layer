# Privacy

Your speech stays on your Mac.
The words made from it go to the model you picked, and that is the only place they go unless you turn on the Jev prototype below.
Voice Layer has no account, no server and no analytics of its own.

## What leaves the Mac

| You picked | Who gets the text |
| --- | --- |
| Claude Opus or Claude Haiku | Anthropic, through the Claude Code you are signed in to |
| GPT-6.3-Astra or GPT-6-Luna | OpenAI, through the Codex you are signed in to |
| Gemma 4 E2B | nobody: it runs on your Mac |

A fresh install starts on Claude Opus.

Each turn sends the model:

- what you said, as text, never as sound;
- what was said earlier in the same conversation: the last six exchanges for Gemma, and everything since the session began for Claude and Codex, whose session stays open between turns;
- Voice's instructions and, in an app with a file, that app's name, its tools' descriptions and its `VOICE.md`;
- what the app's tools print when the model runs them, which can be your own data, such as a calendar.

Anthropic and OpenAI handle that text under your own agreement with them, including whether they keep it or train on it.

## Listening

- At level 1 the microphone is on only from one tap to the next.
- At levels 2 and 3, hands-free, it stays on while Voice is running and not paused. What it hears is turned into text on the Mac.
- An app that uses Voice's microphone gets the words of its own takes, and what it does with them is up to that app.

## The Jev prototype, off by default

One hands-free setting, `wakeMode jev`, sends text to one more company.
While it is on, the text of everything the microphone hears in the room that names no app goes to [TypeSafe](https://typesafe.ai)'s API, other people's words included, to decide whether it was meant for Voice.
It needs your own TypeSafe key and stays off until you [turn it on](../app/README.md#prototype-jev-decides-with-no-name).
The other prototype, waking by name, decides on the Mac.

## What is kept on the Mac

| What | Where |
| --- | --- |
| The conversation | in memory only, in Voice and in the Claude or Codex session it runs; gone when Voice quits, the model changes or the app it belongs to quits |
| Your settings: model, level, voices | Voice's preferences, `com.revvu.Voice` |
| Keys you add | the login Keychain, service `Voice` |
| Each app's file and working folder | `~/.config/voice-layer/apps` |
| The folder a Claude or Codex session runs in | `~/Library/Application Support/Voice`, deleted when the session ends |
| Speech models | `~/.cache/fluidaudio/Models` and `~/Library/Application Support/FluidAudio/Models` |

Recordings and transcripts are not saved.
Voice asks Claude Code to save no session.
Voice's log lines, in Console, say which app and model a turn used and how long it took.
They hold none of your words, with one exception: a first word that sounds like the names of two of your apps is logged with both names.
Dictated words go to the field you are in, or to the clipboard when Voice may not type.

An app's tools can keep whatever they like: read the app's own documents for that.

## What is downloaded

Building and first use fetch code from GitHub and Microsoft's NuGet, and models from GitHub and Hugging Face.
Those sites see an ordinary download from your address.
Nothing you say is part of it.

## Permissions

- **Microphone**, to hear you.
- **Accessibility**, only if you use dictation: it lets Voice type the words where your cursor is. Voice never reads the screen or the field.

## Remove everything

1. Quit Voice.
2. Run these, which delete the app, its settings and its downloaded models. FluidAudio's folders are shared with any other app that uses that library.

   ```sh
   rm -rf ~/Applications/Voice.app ~/.local/bin/voice
   defaults delete com.revvu.Voice
   rm -rf ~/Library/Application\ Support/Voice ~/Library/Application\ Support/voice-layer
   rm -rf ~/.cache/fluidaudio ~/Library/Application\ Support/FluidAudio
   ```

3. `~/.config/voice-layer/apps` holds your apps' files and anything their tools left there. Look before you delete it.
4. In Keychain Access, delete items whose service is `Voice`, if you added a key.
