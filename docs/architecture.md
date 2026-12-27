# How Voice Layer is put together

Voice Layer is one Mac app that turns speech into text, asks a model, and speaks the answer.
Other apps are reached only through their own command-line tools.
This page is the map; [VISION.md](../VISION.md) says why it has this shape.

## One turn

```mermaid
flowchart LR
    MIC["Microphone"] --> STT["Speech to text<br/>Parakeet, on the Mac"]
    STT --> TURN["Conversation<br/>one per app"]
    TURN <--> MODEL["The model you picked"]
    MODEL <--> TOOL["The app's<br/>command-line tool"]
    TURN --> SAY["Voice<br/>on the Mac"]
```

1. A tap starts the microphone. The app in front, or the one you named, is the app this turn talks to.
2. The next tap ends the recording, and Parakeet writes it down on the Mac.
3. Voice reads that app's file afresh and gives the model your words, the conversation so far and one tool, `run_app`.
4. If the model calls the tool, Voice runs the named program directly, with no shell, at most three times a turn, and hands back what it printed.
5. The reply arrives as a stream. Voice speaks each sentence as soon as it is whole, so you do not wait for the end.

With no file for the app in front, steps 3 and 4 have no tool and it is plain conversation.

## Where the model runs

| Model | Path |
| --- | --- |
| Claude, as a fresh install starts | Voice → agent-link → Claude Code |
| Claude, "(direct)" | Voice → Claude Code |
| Codex | Voice → agent-link → Codex |
| Gemma 4 E2B | Voice → a model server on this Mac, on port 8080 |

Claude Code and Codex run their own tool loop, so Voice cannot run the app's command for them in step 4.
They start `voice-tools` instead, a small [MCP](https://modelcontextprotocol.io) server inside Voice.app.
It offers the same one tool and holds each call to the same rules, because both paths share the code in `AppToolTurn.swift`.

## Ways in

| You are | You use | What you get |
| --- | --- | --- |
| Making an app voice can work | [a config file](voice-layer-apps.md#the-config-file) and a command-line tool | the model runs your tool |
| Making an app with its own talk button | [the `voice` command](voice-layer-apps.md#the-voice-command), or [`VoiceLayerKit`](voice-layer-apps.md#adding-the-swift-library) in Swift | the words of a take, with no model |
| Reaching an app from another device | [voice-serve](voice-serve.md) | turns as text over HTTP |

[The example app](../examples/groceries/README.md) uses the first two together.

## Where the code is

The top of the repository is a Swift package of its own, with no dependencies, so another app can add it by address.
The Mac app in `app/` builds on it.

| Folder | What it holds |
| --- | --- |
| `Sources/VoiceLink` | the attach socket and its lines, shared by Voice, the `voice` command and `VoiceLayerKit` |
| `Sources/VoiceLayerKit` | what an app links: `VoiceListen`, `VoiceWaveform` and `VoicePill` |
| `app/Sources/VoiceCore` | everything with no screen and no sound: turns, conversations, models, apps' files and the runner of their tools |
| `app/Sources/VoiceAudio` | the microphone, speech to text, knowing when you have finished, and the voices |
| `app/Sources/VoiceUI` | the window, the picker and the menu bar, as SwiftUI views |
| `app/Sources/Voice` | the app itself: the floating panel, the hotkeys and the wiring |
| `app/Sources/voice-tools` | the tool server Claude Code and Codex start |
| `app/Sources/voice-serve` | the server with text in and out |
| `app/Sources/voice-cli` | the `voice` command; it cannot be named `voice` here because the disk ignores case and `Voice` is the app |
| `app/Sources/voice-check` | the test harness ([how to use it](../app/README.md#voice-check-the-test-harness)); it is not part of what you see |
| `experiments/` | how models, voices and speech to text were measured |
| `design/` | the drawings the screens follow |

### Inside VoiceCore

| Look for | In |
| --- | --- |
| a turn's states | `Conversation.swift`, with one table of turn-taking (`TurnTable`), a preset per level |
| which app a turn talks to | `AppTurns.swift` |
| one conversation per app | `AppInstances.swift` |
| an app's file and its checks | `HostApp.swift` |
| the rules a tool call is held to | `AppToolTurn.swift` |
| running a tool | `CommandRunner.swift`, on swift-subprocess; `ShellWords.swift` splits a command sent as one string |
| the kinds of model | `ClaudeCodeModel.swift`, `AgentLinkModel.swift`, `OpenAIStyleClient.swift` for any OpenAI-style server, and `AppleModel.swift` |
| the models in the picker | `ModelsFile.swift` (`ModelsFile.offered`) and `experiments/models.json` |
| when you have finished talking | `EndOfSpeech.swift`; its two models run in `VoiceAudio/TurnModels.swift` |
| an app's own takes | `Attach.swift`, and `LiveWords.swift` for words shown as they are said |

To add a model of a new kind, implement the protocol in `LanguageModel.swift`; the rest of a turn does not change.

### Inside VoiceAudio

There is one `AVAudioEngine`: the microphone feeds a frame sink, and the voice plays through a player node.
Everything that listens reads that sink, so a test can push a recording into it in place of the microphone.

Three things it handles are easy to break:

- **The audio setup changes.** When another app or a headset switches the microphone or speakers, macOS stops the engine. It restarts what was running, listening included. A reply cut by the switch ends, and the next turn works.
- **The microphone's sample rate.** The tap takes the input device's live rate, not the one the engine last read: AirPods Pro run their microphone at 24 kHz while the engine still reads 48 kHz. If the tap is refused anyway, the engine resets and tries once more.
- **A reply always finishes.** The voice never waits on sound the output cannot play. Such sound counts as unplayed at once, and a sentence counts as spoken only if some of it played.

## Limits set on purpose

- No shell, and no program the app's file does not name.
- No reading of an app's screen or files.
- No tool or conversation shared between two apps.
- No special case for any app.
