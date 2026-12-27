**Verdict (likely, unconfirmed on the laptop): the lines were there, but their text is redacted.**
Every Voice line reaches the unified log through `NSLog("%@", line)`, and macOS stores that argument as `<private>`.
So a search for the text ("Voice: wake", "Voice:") finds nothing even when the app logged plenty, and a search by process finds rows that read only `(Foundation) <private>`.
Whether his voice was heard cannot be told from the laptop's log as it stands; it can be told from voice-check, which is what the tables above do.
The bench answers that half: with the shipped -45 dBFS line, his quiet laptop clips do start and end turns, but a pause of 0.7 s or more cuts him off, and some clips never start a turn at all (the per-clip table above).
And with media playing in the room, the shipped line can start a turn that does not end until the media stops (b03, and its 30 s loop): a wake line is written only when a segment ends, so such a session writes none.

The evidence:

- The app's log hooks default to NSLog with the line as a `%@` argument: `Conversation.log` (app/Sources/VoiceCore/Conversation.swift:260), `AppTurns.log` (AppTurns.swift:53), `AppInstances.log` (AppInstances.swift:73) and `PlaceVoices.log` (PlaceVoices.swift:41). Nothing in app/Sources/Voice replaces them.
- The wake lines are written once per segment, and only when a segment ends: "wake dropped … (no words)" (Conversation.swift:497) and "wake named / not open / dropped" (Conversation.swift:519). A Level 2 name-mode session in which no segment ever starts writes no wake line.
- Such a session still writes lines with no speech at all: "active app … (start)" at launch and "active app … (front)" on every change of the front app (AppTurns.swift:110–118, called from VoiceApp.swift:354 and its didActivateApplication observer), plus "instance started …" for each open app with a config (AppInstances.swift:168). Two hours of use with Voice running would leave many rows.
- On the server (macOS 26.5.2), a test binary named Voice calling `NSLog("%@", "Voice: wake dropped 1.2s decided 0.40s")` and `NSLog("Voice: … \(x)")`: `log show --predicate 'process == "Voice"'` lists both as `Df Voice[…] (Foundation) <private>`; `--predicate 'eventMessage CONTAINS "Voice:"'` lists nothing; `--predicate 'subsystem == "com.revvu.Voice"'` lists nothing (NSLog lines have an empty subsystem and category). Both forms are redacted, and `--info --debug` changes nothing (NSLog writes at the Default level).
- Apple's `os_log(5)` man page: "Default level logging is enabled and persisted to disk", and `Enable-Private-Data` defaults to false, so private arguments are not captured unless a logging profile turns them on.
- In zsh, `log` is a shell builtin ("log: too many arguments"); `log show …` must be called as `/usr/bin/log`. A search typed as `log show` in zsh fails before it reaches the log.
- voice-check routes these same lines into its JSON output instead (app/Sources/voice-check/VoiceCheck.swift:410, 416, 426), so the server's log never holds them; the bench's raw lines are the per-clip record of whether a segment started.

To confirm on the laptop (agents never reach into it), over a window in which Voice was running:

```sh
/usr/bin/log show --last 3h --style compact --predicate 'process == "Voice"' | grep -c '<private>'
```

A count above zero confirms the verdict: the app logged, and the text was redacted.
Zero means Voice was not running in that window, or not under that process name.
To read the lines themselves, quit Voice and start it from Terminal, where NSLog also prints each line to stderr: `/path/to/Voice.app/Contents/MacOS/Voice 2>&1 | grep 'Voice:'`.
