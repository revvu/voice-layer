import AppKit
import ArgumentParser
@preconcurrency import AVFoundation
import CoreAudio
import Foundation
import SwiftUI
import VoiceAudio
import VoiceCore
@_spi(VoiceCheck) import VoiceLayerKit
import VoiceLink
import VoiceUI

/// The test harness, kept out of the app: runs spoken turns from audio files without the window, and renders
/// the window's states to PNG for the board check. Run it as Voice.app/Contents/MacOS/voice-check, so the
/// bundle's speech permission and resources apply.
@main
struct VoiceCheck: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "voice-check",
        abstract: "Run Voice's turns from audio files, or render its screens.")

    @Option(name: .long, parsing: .upToNextOption, help: "Audio files, one per turn, sharing memory.")
    var audio: [String] = []

    @Option(name: .long, parsing: .upToNextOption, help: "Audio files, one turn each, spoken hands-free into the frame sink at real-time pace; the detector ends each turn.")
    var converse: [String] = []

    @Option(name: .long, parsing: .upToNextOption, help: "STATE OUT.png: idle, attached (idle, naming the app Brindle), listening, thinking, speaking, hands-free, hands-free-wake (hands-free in the wake mode name), hands-free-dropped (the same after a dropped turn), picker, picker-voices (the picker's Voice section for a sample app, two voices held elsewhere), menubar-icon (the menu bar icon's four shapes) pill (the listening pill) or pill-active-app (the pill naming the active app), pill-dictation (the pill while he dictates: dictating, writing, no permission), pill-attached (an attached app's take: speaking, quiet, its own waveform, writing), waveform-embedded (the waveform view in the pill's and two apps' styles) reply-text (a voice-off app's reply in the pill and the window; --reply sets it), text-input (the pill an app places, in its three input modes) or text-input-in-app (that pill in two apps' own colours).")
    var render: [String] = []

    @Option(name: .long, parsing: .upToNextOption, help: "WAV files, each run through exactly the app's dictation path (the shared Parakeet v2, OpenSuperWhisper's two edge steps, the session's own transcribe); one JSON line per file with its text. Nothing is typed.")
    var dictate: [String] = []

    @Option(help: "A model id from models.json: the model every turn uses (default: its default_model).")
    var model: String?

    @Option(help: "With --audio: an app's config file, attached to every turn without the lookup.")
    var hostApp: String?

    @Option(help: "With --audio: a bundle identifier, as if that app were in front. Each turn looks its file up in ~/.config/voice-layer/apps, as the app does.")
    var app: String?

    @Option(help: "A script of apps launching, turns and quits, one step per line: launch BUNDLE_ID, turn BUNDLE_ID AUDIO (that app comes to the front, then he talks), talk AUDIO (he talks, no app comes to the front), quit BUNDLE_ID. Each app has its own conversation, as in the app; AUDIO is relative to the script.")
    var script: String?

    @Option(help: "With --app, --script or --wake: the folder of the apps' config files (default ~/.config/voice-layer/apps).")
    var appsFolder: String?

    @Option(help: "With --converse at level 2: the prototype wake mode. name: a clip is a turn only if it opens with an app's name; jev: a clip that opens with an app's name goes to it; for any other, Jev (TypeSafe, his key from the Keychain) decides from its text whether it is said to Voice, and it goes to the app Jev names, else the app in front. Any other clip is dropped.")
    var wake: String?

    @Option(help: "With --wake jev: the \"said to Voice?\" score Jev's answer must reach for a turn, at or above (default 0.56).")
    var jevThreshold: Double?

    @Option(help: "With --wake: a bundle identifier marked as open, as --script's launch step does (repeatable).")
    var running: [String] = []

    @Option(help: "With --wake: the app in front when the run starts (a bundle identifier), as the app is told when Voice starts; a turn that names no app goes to it.")
    var front: String?

    @Option(help: "With a Claude Code or agent-link model: the folder its session folders go in, and stay in (each holds the session's tools.jsonl).")
    var claudeDir: String?

    @Option(help: "A speech-to-text row id (default: models.json's default_stt).")
    var stt: String?

    @Option(help: "Stop each reply this many seconds after its voice starts (the scripted Stop).")
    var stopAfter: Double?

    @Option(help: "The boards file, for render sizes.")
    var boards: String = "../design/boards.json"

    @Option(help: "The prototype level: 2 (hands-free) for --converse; the level the picker render shows chosen (default 1).")
    var level: Int?

    @Option(help: "Override the drawn input or voice level (0 to 1) for a render.")
    var drawnLevel: Double?

    @Option(help: "Level 3: FILE@SECONDS speaks FILE into the frame sink SECONDS after the first reply's voice starts, over it.")
    var barge: String?

    @Flag(help: "Try to turn on echo cancellation (voice processing) on the input node, and report what happened.")
    var probeVoiceProcessing = false

    @Flag(help: "Switch the speakers' sample rate while the voice plays and while it is idle, through the app's own engine, and report what was heard after each switch. Never touches the microphone.")
    var deviceSwitch = false

    @Option(help: "With --device-switch: where the speakers' original rate is recorded (default original-output.json).")
    var original: String = "original-output.json"

    @Option(help: "Set the speakers' rate back from a file --device-switch recorded, after a run killed midway.")
    var restoreOutput: String?

    @Option(help: "A folder: each FluidAudio voice on the list (or --voice-model's) speaks a fixed sentence and its preview line through the speaker's shared sentence path, recorded from the output's mixer into one WAV each; one JSON line per file with its duration and peak, and per model its load seconds and a one-sentence reply's seconds to its first buffer. Run as Voice.app/Contents/MacOS/voice-check, so the models load from Voice's own compile cache.")
    var speakVoices: String?

    @Option(help: "With --speak-voices: only this model's voices (paradee, supertonic, chatterbox-nano).")
    var voiceModel: String?

    @Option(help: "Serve the attach socket at this path, as Voice does, with --clips standing in for the microphone: each take an app starts plays the next clip, then quiet, into the frame sink at real-time pace. One JSON line per take and say. Ends after --serve-for seconds.")
    var serve: String?

    @Option(name: .long, parsing: .upToNextOption, help: "With --serve: the clips each take plays, in turn.")
    var clips: [String] = []

    @Option(help: "With --serve: how long to serve, in seconds (default 300).")
    var serveFor: Double = 300

    @Option(help: "With --serve: a folder where each say's output is recorded from the mixer, one WAV per say.")
    var sayRecord: String?

    @Option(help: "With --render reply-text: the reply drawn, in place of the board's sample; the whole of the window's scroll is also written beside OUT.png as OUT-full.png.")
    var reply: String?

    @Option(help: "With --audio: the model replies this text every turn and no model runs (model \"scripted\" in each line): checks what Voice does with a reply, not a model.")
    var scriptedReply: String?


    mutating func run() async throws {
        if scriptedReply != nil {
            // Every other mode is chosen before --audio's turns, and --script and --converse run a real model.
            let other = speakVoices != nil || serve != nil || probeVoiceProcessing || restoreOutput != nil || deviceSwitch
                || !dictate.isEmpty || !render.isEmpty || !converse.isEmpty || script != nil
            guard !audio.isEmpty, !other else {
                throw ValidationError("--scripted-reply goes with --audio and no other mode: the others would not use it")
            }
        }
        if let speakVoices {
            let only = try voiceModel.map { name in
                guard let m = FluidModel(rawValue: name) else { throw ValidationError("--voice-model: no model \(name)") }
                return m
            }
            try await runSpeakVoices(to: speakVoices, only: only)
            return
        }
        if hostApp != nil || app != nil {
            guard !audio.isEmpty, script == nil, hostApp == nil || app == nil else {
                throw ValidationError("--app BUNDLE_ID or --host-app FILE goes with --audio: an app attaches to level 1 turns only")
            }
        }
        if let serve {
            guard !clips.isEmpty else { throw ValidationError("--serve SOCKET needs --clips FILE…") }
            try await runServe(at: serve)
            return
        }
        if probeVoiceProcessing {
            try await MainActor.run { [self] in probeEchoCancellation() }
        } else if let restoreOutput {
            try OutputRate.restore(from: restoreOutput)
        } else if deviceSwitch {
            try await runDeviceSwitch()
        } else if !dictate.isEmpty {
            try await runDictate()
        } else if render.count == 2 {
            try await MainActor.run { [self] in try renderState(render[0], to: render[1]) }
        } else if !converse.isEmpty, level == 3 {
            guard let barge, converse.count == 1 else { throw ValidationError("--converse PROMPT --level 3 needs --barge FILE@SECONDS") }
            let parts = barge.split(separator: "@")
            guard parts.count == 2, let after = Double(parts[1]) else { throw ValidationError("--barge FILE@SECONDS") }
            try await runBargeIn(prompt: converse[0], barge: String(parts[0]), after: after)
        } else if !converse.isEmpty {
            guard (level ?? 2) == 2 else { throw ValidationError("--converse runs level 2 or 3") }
            if let wake {
                guard let mode = AppTurns.WakeMode(rawValue: wake) else { throw ValidationError("--wake name or --wake jev") }
                try await runWake(mode)
            } else {
                try await runConverse()
            }
        } else if let script {
            try await runScript(script)
        } else if !audio.isEmpty {
            try await runTurns()
        } else {
            throw ValidationError("Give --dictate FILE…, --audio FILE…, --converse FILE… --level 2, --converse FILE --level 3 --barge FILE@S, or --render STATE OUT.png")
        }
    }

    // MARK: - FluidAudio's voices

    static let sentence = "The quick brown fox jumps over the lazy dog, and then it naps in the sun."

    /// Each listed voice through the app's own speaker: the model's prepare (timed), a one-sentence reply (its seconds
    /// to the first buffer scheduled), then the fixed sentence and the preview line, each recorded to a WAV.
    @MainActor
    func runSpeakVoices(to folder: String, only: FluidModel?) async throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let audio = AudioEngine()
        let speaker = SpeechOut(audio: audio)
        speaker.fluid.log = { line in log(["event": "speaker", "line": line]) }
        try audio.start()
        defer { audio.stop() }
        for model in FluidModel.allCases where only == nil || only == model {
            let t0 = Date()
            try await speaker.fluid.prepare(model)
            let load = Date().timeIntervalSince(t0)
            let first = FluidVoice.voices(of: model)[0]
            speaker.reset()
            speaker.say(Self.sentence, voice: first.id)
            await speaker.finish()
            let toBuffer = speaker.firstBufferSeconds ?? .nan
            log(["event": "first_reply", "model": model.rawValue, "voice": first.id, "load_s": seconds(load),
                 "first_buffer_s": seconds(toBuffer), "total_s": seconds(load + toBuffer),
                 "within_5_s": load + toBuffer <= 5])
            for v in FluidVoice.voices(of: model) {
                for (kind, text) in [("sentence", Self.sentence), ("preview", VoiceChoice.line(v.name))] {
                    let path = (folder as NSString).appendingPathComponent("\(v.model.rawValue).\(v.voice).\(kind).wav")
                    let recorded = try await record(audio, to: path) {
                        speaker.reset()
                        speaker.say(text, voice: v.id)
                        await speaker.finish()
                    }
                    log(["event": "voice", "voice": v.id, "label": v.label, "kind": kind, "file": (path as NSString).lastPathComponent,
                         "duration_s": seconds(recorded.duration), "peak_dbfs": dbfs(recorded.peakDB),
                         "spoken": speaker.spoken, "reply_voice": speaker.replyVoice ?? ""])
                }
            }
            speaker.fluid.keep(voices: [])
        }
    }

    /// Records what the output's mixer plays while `body` runs, into a WAV; its duration and peak in dBFS.
    @MainActor
    func record(_ audio: AudioEngine, to path: String, _ body: () async -> Void) async throws -> (duration: Double, peakDB: Double) {
        let mixer = audio.engine.mainMixerNode
        let format = mixer.outputFormat(forBus: 0)
        let file = try AVAudioFile(forWriting: URL(fileURLWithPath: path), settings: format.settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        let peak = Locked<Float>(0)
        let frames = Locked<Int64>(0)
        let writer = Locked(file)
        mixer.installTap(onBus: 0, bufferSize: 4096, format: format) { buf, _ in
            var m: Float = 0
            for c in 0..<Int(buf.format.channelCount) {
                let x = buf.floatChannelData![c]
                for i in 0..<Int(buf.frameLength) { m = max(m, abs(x[i])) }
            }
            peak.with { $0 = max($0, m) }
            writer.with { try? $0.write(from: buf) }
            frames.with { $0 += Int64(buf.frameLength) }
        }
        await body()
        try await Task.sleep(for: .milliseconds(300))
        mixer.removeTap(onBus: 0)
        let p = peak.with { $0 }
        return (Double(frames.with { $0 }) / format.sampleRate, p > 0 ? 20 * log10(Double(p)) : -.infinity)
    }

    // MARK: - Attach

    /// Voice's attach socket over files: the app's own Attach, SinkTake and AttachSpeech, the microphone replaced by
    /// LivePump, which plays the next clip into the frame sink when a take starts and quiet after it. `voice say`
    /// routes to the named app's voice through --apps-folder's configs, as in the app, and with --say-record is
    /// recorded from the output's mixer. The conversation's controls and the dictation key are the app's own
    /// (AppTurns, Dictation), pressed by lines on stdin: press, hotkey, dictate; each logs whether it acted.
    func runServe(at path: String) async throws {
        let clipPaths = clips
        let serveFor = self.serveFor
        let sayRecord = self.sayRecord
        let appsFolder = self.appsFolder.map { URL(fileURLWithPath: $0) } ?? HostApp.appsFolder
        try await MainActor.run {
            let engine = AudioEngine()
            let speaker = SpeechOut(audio: engine)
            let pump = LivePump(sink: engine.sink)
            var next = 0
            let clipsAudio = try clipPaths.map { try AudioFile.mono16k($0) }
            let taker = SinkTake(audio: engine, startFrames: {
                let i = next % clipsAudio.count
                next += 1
                // Each take hears only its own clip: whatever an earlier take left unplayed is dropped.
                pump.clear()
                _ = pump.enqueue(clipsAudio[i])
                log(["event": "take_audio", "clip": (clipPaths[i] as NSString).lastPathComponent,
                     "clip_s": seconds(Double(clipsAudio[i].count) / LivePump.rate)])
                pump.start()
                return pump.format
            }, stopFrames: { pump.stop() })
            let attach = Attach(taker: taker)
            attach.live = LiveSpeech()
            attach.log = { log(["event": "attach", "line": $0]) }
            attach.microphone = { AttachSpeech.microphoneStatus() }

            // The conversation and dictation, as in the app, with listeners that hear nothing: the controls are
            // what is checked here, not turns.
            let instances = AppInstances { _ in ScriptedReply(text: "") }
            instances.log = { _ in }
            let conversation = Conversation(instances: instances, systemPrompt: "", listener: SilentListener(), speaker: speaker)
            let turns = AppTurns(conversation: conversation)
            turns.log = { log(["event": "turns", "line": $0]) }
            let dictation = Dictation(listener: SilentListener())
            dictation.conversationState = { conversation.state }
            dictation.log = { log(["event": "dictation", "line": $0]) }
            dictation.deliver = { log(["event": "dictated", "text": $0]); return .typed }
            dictation.appHolds = { attach.holds }
            turns.mic = { dictation.mic }
            attach.mic = { MicOwner(conversation: conversation.state, dictation: dictation.state) }

            // Each app's say picks a voice other than the plain one, so the log tells which place a say spoke as.
            let voices = checkVoices(apart: true)
            voices.log = { log(["event": "voice", "line": $0]) }
            let speech = AttachSpeech(audio: engine, speaker: speaker)
            speech.configs = { HostApp.configs(in: appsFolder) }
            speech.voice = { voices.voice(for: $0) }
            speech.holder = { MicOwner(conversation: conversation.state, dictation: dictation.state, listen: attach.taking) }
            var says = 0
            attach.speak = { text, app in
                says += 1
                var failure: Error?
                var said: AttachSpeech.Said?
                let body: () async -> Void = {
                    do { said = try await speech.say(text, for: app) } catch { failure = error }
                }
                var out: [String: Any] = ["event": "said", "app": app ?? NSNull()]
                if let sayRecord {
                    try FileManager.default.createDirectory(atPath: sayRecord, withIntermediateDirectories: true)
                    let file = (sayRecord as NSString).appendingPathComponent("say-\(says).wav")
                    let r = try await record(engine, to: file, body)
                    out["file"] = file
                    out["duration_s"] = seconds(r.duration)
                    out["peak_dbfs"] = dbfs(r.peakDB)
                } else {
                    await body()
                }
                // This say's own playback only: a refused say played nothing, whatever the speaker last said.
                out["place"] = said.map { $0.place ?? NSNull() } ?? NSNull()
                out["voice_id"] = said.map { $0.voice ?? NSNull() } ?? NSNull()
                out["plain_voice_id"] = voices.voice(for: nil) ?? NSNull()
                out["spoken"] = said?.spoken ?? []
                out["refused"] = failure.map { ($0 as? LinkError)?.reason ?? "\($0)" } ?? NSNull()
                log(out)
                if let failure { throw failure }
            }
            attach.onSaid = { if !attach.taking { engine.stop() } }
            attach.onTake = { take in log(["event": "take", "state": "\(take)", "app": attach.takeApp ?? NSNull()]) }

            // The controls, one per line on stdin.
            let controls = AsyncStream.makeStream(of: String.self)
            let reader = Thread {
                while let line = readLine() { controls.continuation.yield(line.trimmingCharacters(in: .whitespaces)) }
                controls.continuation.finish()
            }
            reader.start()
            Task { @MainActor in
                for await control in controls.stream where !control.isEmpty {
                    let before = dictation.mic
                    switch control {
                    case "press": await turns.press()
                    case "hotkey": await turns.hotkey()
                    case "dictate": await dictation.tap()
                    default:
                        log(["event": "control", "control": control, "error": "not a control (press, hotkey, dictate)"])
                        continue
                    }
                    log(["event": "control", "control": control, "holder_before": before.holder,
                         "conversation": "\(conversation.state)", "dictation": dictation.state.rawValue,
                         "open_listens": attach.openListens, "take": "\(attach.take)"])
                }
            }

            let server = LinkServer(path: path)
            Task { @MainActor in
                do {
                    let t0 = Date()
                    _ = try await withTimeout(600) { try await ParakeetSTT.shared.value() }
                    try server.start { connection in Task { @MainActor in attach.serve(connection) } }
                    var st = stat()
                    stat(path, &st)
                    log(["event": "serving", "socket": path, "mode": String(st.st_mode & 0o777, radix: 8),
                         "apps_folder": appsFolder.path, "prepare_s": seconds(Date().timeIntervalSince(t0))])
                    try await Task.sleep(for: .seconds(serveFor))
                    server.stop()
                    log(["event": "stopped", "socket_left": FileManager.default.fileExists(atPath: path)])
                    Foundation.exit(0)
                } catch {
                    log(["event": "error", "error": "\(error)"])
                    server.stop()
                    Foundation.exit(1)
                }
            }
        }
        try await Task.sleep(for: .seconds(serveFor + 700))
    }

    // MARK: - Dictation

    /// The app's dictation path on files: the samples a take would hold, through ParakeetSTT.dictation(), the
    /// speech to text the dictation key uses. The typing is left out: it needs a field and the Mac's permission.
    func runDictate() async throws {
        let stt = ParakeetSTT.dictation()
        let t0 = Date()
        try await withTimeout(600) { try await stt.prepare() }
        log(["event": "ready", "stt": "parakeet-v2 + clip edge padding + quiet clip gain", "prepare_s": seconds(Date().timeIntervalSince(t0))])
        for path in dictate {
            do {
                let samples = try AudioFile.mono16k(path)
                let s = Date()
                let text = try await stt.transcribe(samples)
                log(["audio": (path as NSString).lastPathComponent, "text": text, "samples_in": samples.count,
                     "latency_s": seconds(Date().timeIntervalSince(s))])
            } catch {
                log(["audio": (path as NSString).lastPathComponent, "error": "\(error)"])
            }
        }
    }

    // MARK: - Echo cancellation

    /// Turns on voice processing as level 3 does, on a fresh engine, and reports. On a Mac where the microphone
    /// permission was never answered, touching the input node waits on the prompt: run it under `timeout`.
    @MainActor
    func probeEchoCancellation() {
        log(["event": "probe", "microphone_permission": "\(AVCaptureDevice.authorizationStatus(for: .audio).rawValue)",
             "input_devices": AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices.map(\.localizedName)])
        let audio = AudioEngine()
        do {
            let format = try audio.startMicrophone(voiceProcessing: true)
            log(["event": "voice_processing", "enabled": audio.voiceProcessing == .on, "state": "\(audio.voiceProcessing)",
                 "input_format": "\(format)", "engine_running": audio.engine.isRunning])
        } catch {
            log(["event": "voice_processing", "enabled": false, "state": "\(audio.voiceProcessing)", "start_error": "\(error)"])
        }
        audio.stop()
        Foundation.exit(0)
    }

    // MARK: - Barge-in (level 3)

    /// Level 3 end to end: the prompt is spoken hands-free; `after` seconds after the reply's voice starts, the barge
    /// file is spoken into the frame sink over it, as if he talked over the voice. The frames enter after the input
    /// node, so this proves the interruption's logic, not the echo cancellation (see probeEchoCancellation).
    /// Logs the interrupted turn, the barge turn, and the stop: its latency on the host clock, from the barge's first
    /// frame entering the sink and from its speech starting to the voice's last rendered sample.
    func runBargeIn(prompt: String, barge: String, after: Double) async throws {
        let file = try Resources.modelsFile()
        let row = model.flatMap { file.model($0) } ?? file.model(file.defaultModel)!
        guard let base = ModelFactory.make(row, claudeDir: claudeDir.map { URL(fileURLWithPath: $0) }) else { throw ValidationError("cannot build model \(row.id)") }
        let watched = WatchedModel(base: base)
        let sttRows = STTCatalog.rows(file)
        let sttRow = sttRows.first { $0.id == (stt ?? file.defaultSTT) } ?? sttRows[0]
        try await MainActor.run {
            let engine = AudioEngine()
            let speaker = SpeechOut(audio: engine)
            let engineSTT = STTCatalog.make(sttRow)
            let pump = LivePump(sink: engine.sink)
            let tap = InputTap()
            tap.onAsk = { p, secs in DispatchQueue.main.async { log(["event": "turn_model", "p": Double(p), "ms": (secs * 10000).rounded() / 10]) } }
            let handsFree = HandsFreeListener(audio: engine, stt: engineSTT, tap: tap,
                                              startFrames: { _ in pump.start(); return pump.format }, stopFrames: { pump.stop() })
            let unused = SinkListener(audio: engine, stt: engineSTT, startFrames: { pump.format }, stopFrames: {})
            let conversation = Conversation(model: watched, systemPrompt: try Resources.systemPrompt(), listener: unused,
                                            speaker: speaker, watcher: handsFree)
            conversation.setLevel(.interrupt)
            var events: [SpeechEvent] = []
            handsFree.onEvent = { events.append($0) }
            var said: [(host: Double, text: String)] = []
            speaker.onSay = { said.append((hostNow(), $0)) }
            var records: [(host: Double, record: TurnRecord)] = []
            conversation.onTurnEnd = { records.append((hostNow(), $0)) }
            conversation.onState = { s in if s == .thinking { do { try engine.start() } catch { NSLog("Voice: the audio output did not start: \(error.localizedDescription)") } } }
            Task { @MainActor in
                do {
                    let t0 = Date()
                    try await withTimeout(120) { try await engineSTT.prepare() }
                    speaker.voice = SpeechOut.defaultVoice()
                    await speaker.warm(voice: speaker.voice)
                    try engine.start()
                    log(["event": "ready", "level": 3, "model": row.id, "stt": sttRow.id, "voice": speaker.voice?.name ?? "",
                         "turn_end": turnEnd, "trigger_s": EndOfSpeech.minSpeech, "pre_roll_s": InputTap.defaultPreRoll,
                         "input": "frame sink, raw: the input node is not touched, so echo cancellation is off here",
                         "prepare_s": seconds(Date().timeIntervalSince(t0))])
                    await conversation.press()  // the pause control, from paused: listen
                    guard conversation.phase == .waiting else { throw ModelError("not listening") }
                    try await Task.sleep(for: .seconds(0.5))
                    let p = try AudioFile.mono16k(prompt)
                    _ = pump.enqueue(p)
                    let deadline = Date().addingTimeInterval(Double(p.count) / LivePump.rate + 90)
                    while conversation.state != .speaking && Date() < deadline { try await Task.sleep(for: .milliseconds(2)) }
                    guard conversation.state == .speaking else { throw ModelError("the reply never started speaking") }
                    let voiceStart = hostNow()
                    let b = try AudioFile.mono16k(barge)
                    let speech = LivePump.speech(b)
                    while hostNow() < voiceStart + after { try await Task.sleep(for: .milliseconds(1)) }
                    let at = pump.enqueue(b)
                    pump.mark(at)
                    let speechStartHost = pump.host(ofSample: at + Int(speech.start * LivePump.rate))
                    // The interrupted turn, then the barge turn.
                    let end = Date().addingTimeInterval(120)
                    while records.isEmpty && Date() < end { try await Task.sleep(for: .milliseconds(5)) }
                    try await Task.sleep(for: .milliseconds(800))
                    let lastVoice = engine.lastVoiceSample.with { $0 }
                    while records.count < 2 && Date() < end { try await Task.sleep(for: .milliseconds(5)) }
                    await conversation.waitUntilWaiting()
                    guard records.count >= 2 else { throw ModelError("\(records.count) turns ended within the deadline") }
                    let (cutHost, cut) = records[0]
                    let (_, turn) = records[1]
                    let firstFrame = pump.marked(at)
                    let streams = watched.streams
                    let cancel = streams.first?.ended
                    // Sentences handed to the voice after the interruption, before the barge turn's own reply.
                    let turnStart = host(of: turn.times.endOfSpeech)
                    let saidAfterCancel = said.filter { $0.host > cutHost && $0.host < turnStart }
                    let streamLive = cancel.map { $0 >= speechStartHost } ?? true
                    let started = events.first { $0.kind == .started }
                    var out: [String: Any] = [
                        "event": "barge_in", "prompt": (prompt as NSString).lastPathComponent, "barge": (barge as NSString).lastPathComponent,
                        "model": row.id, "stt": sttRow.id,
                        "barge_after_voice_start_s": seconds((firstFrame ?? 0) - voiceStart),
                        "barge_speech_starts_in_file_s": seconds(speech.start),
                        "interrupted": cut.interrupted, "interrupted_turn_said": cut.said, "interrupted_reply_kept": cut.reply ?? NSNull(),
                        "memory": conversation.memory.exchanges.map { ["said": $0.said, "reply": $0.reply ?? NSNull()] as [String: Any] },
                        "stream_still_writing_when_he_spoke": streamLive,
                        "stream_cancelled": streams.first?.cancelled ?? false,
                        "pieces_delivered_after_cancel": streams.first?.deliveredAfterEnd ?? -1,
                        "sentences_said_after_interrupt": saidAfterCancel.map(\.text),
                        "barge_transcript": turn.said, "barge_reply": turn.reply ?? NSNull(),
                    ]
                    if let s = started { out["detector_started_decided_after_speech_start_s"] = seconds(s.decided - s.at) }
                    out["interrupt_handled_after_speech_start_s"] = seconds(cutHost - speechStartHost)
                    if let c = cancel { out[streamLive ? "stream_cancelled_after_speech_start_s" : "stream_finished_before_speech_start_s"] = seconds(abs(c - speechStartHost)) }
                    if let v = lastVoice {
                        out["last_voice_sample_host_s"] = seconds(v)
                        out["stop_latency_from_first_frame_s"] = firstFrame.map { seconds(v - $0) } ?? NSNull()
                        out["stop_latency_from_speech_start_s"] = seconds(v - speechStartHost)
                    } else {
                        out["stop_latency_from_first_frame_s"] = NSNull()
                        out["error"] = "the voice's last rendered sample was not seen"
                    }
                    if let e = turn.error ?? cut.error { out["turn_error"] = e }
                    log(out)
                    await conversation.press()  // pause
                    engine.stop()
                    Foundation.exit(0)
                } catch {
                    log(["event": "error", "error": "\(error)"])
                    Foundation.exit(1)
                }
            }
        }
        try await Task.sleep(for: .seconds(3600))
    }

    // MARK: - Hands-free conversation

    /// Level 2 end to end: the files are spoken one after another into the frame sink at real-time pace, with silence
    /// between them as a quiet room would give, each starting 0.5 s after the voice stops, like a person answering.
    /// Nothing is clicked: the detector starts and ends each turn. One JSON line per turn, times in seconds.
    func runConverse() async throws {
        let file = try Resources.modelsFile()
        let row = model.flatMap { file.model($0) } ?? file.model(file.defaultModel)!
        guard let base = ModelFactory.make(row, claudeDir: claudeDir.map { URL(fileURLWithPath: $0) }) else { throw ValidationError("cannot build model \(row.id)") }
        let sttRows = STTCatalog.rows(file)
        let sttRow = sttRows.first { $0.id == (stt ?? file.defaultSTT) } ?? sttRows[0]
        let files = converse
        try await MainActor.run {
            let engine = AudioEngine()
            let speaker = SpeechOut(audio: engine)
            let engineSTT = STTCatalog.make(sttRow)
            let pump = LivePump(sink: engine.sink)
            let tap = InputTap()
            tap.onAsk = { p, secs in DispatchQueue.main.async { log(["event": "turn_model", "p": Double(p), "ms": (secs * 10000).rounded() / 10]) } }
            let handsFree = HandsFreeListener(audio: engine, stt: engineSTT, tap: tap,
                                              startFrames: { _ in pump.start(); return pump.format }, stopFrames: { pump.stop() })
            let unused = SinkListener(audio: engine, stt: engineSTT, startFrames: { pump.format }, stopFrames: {})
            let conversation = Conversation(model: base, systemPrompt: try Resources.systemPrompt(), listener: unused,
                                            speaker: speaker, watcher: handsFree)
            conversation.setLevel(.handsFree)
            var events: [SpeechEvent] = []
            handsFree.onEvent = { events.append($0) }
            conversation.onState = { s in if s == .thinking { do { try engine.start() } catch { NSLog("Voice: the audio output did not start: \(error.localizedDescription)") } } }
            Task { @MainActor in
                do {
                    let t0 = Date()
                    try await withTimeout(120) { try await engineSTT.prepare() }
                    speaker.voice = SpeechOut.defaultVoice()
                    await speaker.warm(voice: speaker.voice)
                    try engine.start()
                    log(["event": "ready", "level": 2, "model": row.id, "stt": sttRow.id, "voice": speaker.voice?.name ?? "",
                         "turn_end": turnEnd, "tail_s": conversation.tail, "prepare_s": seconds(Date().timeIntervalSince(t0))])
                    await conversation.press()  // the pause control, from paused: listen
                    guard conversation.phase == .waiting else { throw ModelError("not listening") }
                    try await Task.sleep(for: .seconds(0.5))
                    for path in files {
                        let x = try AudioFile.mono16k(path)
                        let speech = LivePump.speech(x)
                        var record: TurnRecord?
                        conversation.onTurnEnd = { record = $0 }
                        events.removeAll()
                        let at = pump.enqueue(x)
                        let trueStart = Double(at) / LivePump.rate + speech.start
                        let trueEnd = Double(at) / LivePump.rate + speech.end
                        let deadline = Date().addingTimeInterval(Double(x.count) / LivePump.rate + 90)
                        while record == nil && Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
                        var out: [String: Any] = ["audio": (path as NSString).lastPathComponent, "model": row.id, "stt": sttRow.id,
                                                  "true_start_s": seconds(trueStart), "true_end_s": seconds(trueEnd),
                                                  "longest_inner_pause_s": seconds(speech.longestPause)]
                        let starts = events.filter { $0.kind == .started }
                        let ends = events.filter { $0.kind == .ended }
                        out["detected_start_s"] = starts.first.map { seconds($0.at) } ?? NSNull()
                        out["detected_end_s"] = ends.first.map { seconds($0.decided) } ?? NSNull()
                        out["end_delay_s"] = ends.first.map { seconds($0.decided - trueEnd) } ?? NSNull()
                        out["ended_before_true_end"] = ends.filter { $0.decided < trueEnd - 0.05 }.count
                        out["ended_by"] = ends.isEmpty ? "nothing" : "detector"
                        out["clicks"] = 0
                        if let r = record {
                            out["transcript"] = r.said
                            out["reply"] = r.reply ?? NSNull()
                            let endWall = pump.wall(trueEnd)
                            out["first_word_s"] = r.times.firstAudio.map { seconds($0.timeIntervalSince(endWall)) } ?? NSNull()
                            out["end_handled_s"] = seconds(r.times.endOfSpeech.timeIntervalSince(endWall))
                            if let e = r.error { out["error"] = e }
                        } else {
                            out["error"] = "no turn ended within the deadline"
                        }
                        out["voice"] = ["sentences_spoken": speaker.spoken.count, "buffers_played": speaker.playedBuffers]
                        log(out)
                        await conversation.waitUntilWaiting()
                        try await Task.sleep(for: .seconds(0.5))  // he answers 0.5 s after the voice stops
                    }
                    await conversation.press()  // pause
                    engine.stop()
                    Foundation.exit(0)
                } catch {
                    log(["event": "error", "error": "\(error)"])
                    Foundation.exit(1)
                }
            }
        }
        try await Task.sleep(for: .seconds(3600))
    }

    // MARK: - Wake mode

    /// Level 2 in a wake mode, end to end: the clips are spoken one after another into the frame sink at real-time
    /// pace, as in runConverse, through the app's own glue (AppTurns, one instance per open app with a config). Each
    /// clip waits at most its length plus 3 s for the wake decision; a clip with no decision, or a dropped one, is
    /// logged with no transcript field. One JSON line per clip; a wake line (never his words) per decision.
    func runWake(_ mode: AppTurns.WakeMode) async throws {
        let file = try Resources.modelsFile()
        let row = model.flatMap { file.model($0) } ?? file.model(file.defaultModel)!
        let sttRows = STTCatalog.rows(file)
        let sttRow = sttRows.first { $0.id == (stt ?? file.defaultSTT) } ?? sttRows[0]
        let claudeDir = self.claudeDir.map { URL(fileURLWithPath: $0) }
        let appsFolder = self.appsFolder.map { URL(fileURLWithPath: $0) } ?? HostApp.appsFolder
        let open = Set(running)
        let files = converse
        try await MainActor.run {
            let engine = AudioEngine()
            let speaker = SpeechOut(audio: engine)
            let engineSTT = STTCatalog.make(sttRow)
            let pump = LivePump(sink: engine.sink)
            let tap = InputTap()
            tap.onAsk = { p, secs in DispatchQueue.main.async { log(["event": "turn_model", "p": Double(p), "ms": (secs * 10000).rounded() / 10]) } }
            let handsFree = HandsFreeListener(audio: engine, stt: engineSTT, tap: tap,
                                              startFrames: { _ in pump.start(); return pump.format }, stopFrames: { pump.stop() })
            let unused = SinkListener(audio: engine, stt: engineSTT, startFrames: { pump.format }, stopFrames: {})
            let prompt = try Resources.systemPrompt()
            let calls = Locked(0)
            let instances = AppInstances { app in
                CountedModel(base: ModelFactory.make(row, for: app, systemPrompt: prompt, claudeDir: claudeDir) ?? AppleModel(),
                             calls: calls)
            }
            instances.lookup = { HostApp.lookup(bundleID: $0, in: appsFolder) }
            instances.running = { open }
            instances.log = { log(["event": "instance", "line": $0]) }
            let conversation = Conversation(instances: instances, systemPrompt: prompt, listener: unused,
                                            speaker: speaker, watcher: handsFree)
            let turns = AppTurns(conversation: conversation)
            turns.configs = { HostApp.configs(in: appsFolder) }
            var jevLines: [String] = []
            turns.log = { l in
                if l.hasPrefix("Voice: jev ") { jevLines.append(l) }
                log(["event": "lookup", "line": l])
            }
            if let jevThreshold { turns.jevThreshold = jevThreshold }
            // A run on a Mac nobody watches can't answer the Keychain's prompt to let voice-check read the key, so
            // run.sh may hand it over in TYPESAFE_API_KEY (read with `security`, never written to a file); else the
            // Keychain, as the app reads it.
            if let k = ProcessInfo.processInfo.environment["TYPESAFE_API_KEY"], !k.isEmpty { turns.jevKey = { k } }
            var wakeLines: [String] = []
            conversation.log = { wakeLines.append($0); log(["event": "wake", "line": $0]) }
            turns.wakeMode = mode
            conversation.setLevel(.handsFree)
            var events: [SpeechEvent] = []
            handsFree.onEvent = { events.append($0) }
            var states: [TurnState] = []
            conversation.onState = { s in
                states.append(s)
                if s == .thinking { do { try engine.start() } catch { NSLog("Voice: the audio output did not start: \(error.localizedDescription)") } }
            }
            Task { @MainActor in
                do {
                    let t0 = Date()
                    try await withTimeout(120) { try await engineSTT.prepare() }
                    await speaker.warm(voice: SpeechOut.defaultVoice())
                    try engine.start()
                    instances.reconcile(running: open, reason: .voiceStart)
                    if let front = self.front { turns.activated(front, .start) }
                    log(["event": "ready", "level": 2, "wake": mode.rawValue, "front": turns.activeApp ?? NSNull(), "jev_threshold": mode == .jev ? turns.jevThreshold : NSNull(), "model": row.id, "stt": sttRow.id,
                         "voice": speaker.voice?.name ?? "", "apps_folder": appsFolder.path, "running": open.sorted(),
                         "turn_end": turnEnd, "tail_s": conversation.tail, "prepare_s": seconds(Date().timeIntervalSince(t0))])
                    await conversation.press()  // the pause control, from paused: listen
                    guard conversation.phase == .waiting else { throw ModelError("not listening") }
                    try await Task.sleep(for: .seconds(0.5))
                    for path in files {
                        let x = try AudioFile.mono16k(path)
                        let speech = LivePump.speech(x)
                        var record: TurnRecord?
                        conversation.onTurnEnd = { record = $0 }
                        events.removeAll()
                        states.removeAll()
                        let linesBefore = wakeLines.count
                        let jevBefore = jevLines.count
                        let callsBefore = calls.with { $0 }
                        let at = pump.enqueue(x)
                        let trueStart = Double(at) / LivePump.rate + speech.start
                        let trueEnd = Double(at) / LivePump.rate + speech.end
                        let decideBy = Date().addingTimeInterval(Double(x.count) / LivePump.rate + 3)
                        while wakeLines.count == linesBefore && Date() < decideBy { try await Task.sleep(for: .milliseconds(5)) }
                        let line = wakeLines.count > linesBefore ? wakeLines[linesBefore] : nil
                        let decision = line.map { l -> String in
                            if l.hasPrefix("Voice: wake named") { return "named" }
                            if l.hasPrefix("Voice: wake not open") { return "not_open" }
                            return "dropped"
                        } ?? "none"
                        if decision == "named" || decision == "not_open" {
                            let deadline = Date().addingTimeInterval(90)
                            while record == nil && Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
                        }
                        var out: [String: Any] = ["audio": (path as NSString).lastPathComponent, "model": row.id, "stt": sttRow.id,
                                                  "true_start_s": seconds(trueStart), "true_end_s": seconds(trueEnd),
                                                  "wake": decision, "wake_line": line ?? NSNull()]
                        out["route"] = decision == "named" || decision == "not_open" ? turns.route?.rawValue ?? NSNull() : NSNull()
                        if mode == .jev { out["jev_line"] = jevLines.count > jevBefore ? jevLines[jevBefore] : NSNull() }
                        let starts = events.filter { $0.kind == .started }
                        let ends = events.filter { $0.kind == .ended }
                        out["detected_start_s"] = starts.first.map { seconds($0.at) } ?? NSNull()
                        out["end_delay_s"] = ends.first.map { seconds($0.decided - trueEnd) } ?? NSNull()
                        out["ended_before_true_end"] = ends.filter { $0.decided < trueEnd - 0.05 }.count
                        out["shown_states"] = states.map(\.rawValue)
                        out["model_calls"] = calls.with { $0 } - callsBefore
                        out["clicks"] = 0
                        if let r = record {
                            out["instance"] = conversation.current.id ?? "plain"
                            out["active_app"] = turns.activeApp ?? NSNull()
                            out["transcript"] = r.said
                            out["reply"] = r.reply ?? NSNull()
                            let endWall = pump.wall(trueEnd)
                            out["first_word_s"] = r.times.firstAudio.map { seconds($0.timeIntervalSince(endWall)) } ?? NSNull()
                            out["end_handled_s"] = seconds(r.times.endOfSpeech.timeIntervalSince(endWall))
                            if !r.toolCalls.isEmpty { toolTimes(r, into: &out) }
                            if let e = r.error { out["error"] = e }
                        } else if decision == "named" || decision == "not_open" {
                            out["error"] = "no turn ended within the deadline"
                        }
                        log(out)
                        await conversation.waitUntilWaiting()
                        try await Task.sleep(for: .seconds(0.5))  // the next clip 0.5 s after the voice stops
                    }
                    await conversation.press()  // pause
                    engine.stop()
                    Foundation.exit(0)
                } catch {
                    log(["event": "error", "error": "\(error)"])
                    Foundation.exit(1)
                }
            }
        }
        try await Task.sleep(for: .seconds(3600))
    }

    // MARK: - Turns

    func runTurns() async throws {
        let file = try Resources.modelsFile()
        let hostApp = try loadHost()
        let bundleID = app
        let row = model.flatMap { file.model($0) } ?? file.model(file.defaultModel)!
        let sttRows = STTCatalog.rows(file)
        let sttRow = sttRows.first { $0.id == (stt ?? file.defaultSTT) } ?? sttRows[0]
        let scripted = scriptedReply
        let modelID = scripted == nil ? row.id : "scripted"
        let claudeDir = self.claudeDir.map { URL(fileURLWithPath: $0) }
        let appsFolder = self.appsFolder.map { URL(fileURLWithPath: $0) } ?? HostApp.appsFolder
        let stopAfter = self.stopAfter
        let files = audio
        // --host-app with no --app stands in for an app in front under this made-up identifier.
        let front = bundleID ?? (hostApp != nil ? "host-app" : nil)
        try await MainActor.run {
            let engine = AudioEngine()
            let speaker = SpeechOut(audio: engine)
            let engineSTT = STTCatalog.make(sttRow)
            let feeder = FileFeeder(sink: engine.sink)
            // No microphone: the frames come from the files through the same sink.
            let listener = SinkListener(audio: engine, stt: engineSTT, startFrames: { feeder.format }, stopFrames: {})
            let prompt = try Resources.systemPrompt()
            let instances = AppInstances { app in
                WatchedModel(base: scripted.map { ScriptedReply(text: $0) as any LanguageModel }
                             ?? ModelFactory.make(row, for: app, systemPrompt: prompt, claudeDir: claudeDir) ?? AppleModel())
            }
            let conversation = Conversation(instances: instances, systemPrompt: prompt, listener: listener, speaker: speaker)
            // Each turn starts as the app's does (AppTurns): the app's instance, looked up afresh, then the turn in it,
            // on the one model. --app stands in for the active app; --host-app for what the lookup found. No names
            // are called here (no config list): that is --script's.
            instances.lookup = { id in hostApp.map { .app($0) } ?? HostApp.lookup(bundleID: id, in: appsFolder) }
            instances.log = { _ in }
            let voices = checkVoices()
            voices.log = { log(["event": "voice", "line": $0]) }
            instances.voice = { voices.voice(for: $0) }
            instances.loadVoice = { id in Task { await speaker.warm(id) } }
            let turns = AppTurns(conversation: conversation)
            var lookups: [String] = []
            turns.log = { if $0.hasPrefix("Voice: active app \(front ?? "unknown"):") { lookups.append($0) } }
            turns.activated(front)
            var outputLevels: [(Date, Double)] = []
            engine.onOutputLevel = { outputLevels.append((Date(), $0)) }
            conversation.onState = { s in
                if s == .thinking { do { try engine.start() } catch { NSLog("Voice: the audio output did not start: \(error.localizedDescription)") } }
            }
            Task { @MainActor in
                do {
                    let t0 = Date()
                    try await withTimeout(120) { try await engineSTT.prepare() }
                    let plain = voices.voice(for: nil)
                    if let plain { await speaker.warm(plain) }
                    var ready: [String: Any] = ["event": "ready", "model": modelID, "stt": sttRow.id,
                                                "voice": plain.flatMap { AVSpeechSynthesisVoice(identifier: $0)?.name } ?? "",
                                                "prepare_s": seconds(Date().timeIntervalSince(t0))]
                    if let bundleID { ready["app"] = bundleID }
                    log(ready)
                    for path in files {
                        try feeder.load(path)
                        var record: TurnRecord?
                        var shown: String?
                        conversation.onTurnEnd = { record = $0; shown = conversation.shownReply?.text }
                        await turns.press()
                        try await feeder.playRealTime()
                        await conversation.endTurn()
                        // The turn picked its instance once his words were written down.
                        let host = conversation.app
                        var stoppedAt: Date?
                        if let stopAfter {
                            while conversation.state == .thinking { try await Task.sleep(for: .milliseconds(5)) }
                            if conversation.state == .speaking {
                                try await Task.sleep(for: .seconds(stopAfter))
                                stoppedAt = Date()
                                conversation.stopReply()
                            }
                        }
                        await conversation.waitUntilIdle()
                        if stoppedAt != nil { try await Task.sleep(for: .milliseconds(800)) }
                        guard let r = record else { continue }
                        var row: [String: Any] = [
                            "audio": (path as NSString).lastPathComponent, "model": modelID, "stt": sttRow.id,
                            "transcript": r.said, "reply": r.reply ?? NSNull(), "stopped": r.stopped,
                        ]
                        if hostApp != nil || bundleID != nil {
                            row["lookup"] = lookups.last ?? NSNull()
                            row["host_app"] = host.map { ["name": $0.name, "folder": $0.folder.path,
                                                          "tools": $0.tools.map { ["name": $0.name, "command": $0.command] }] as [String: Any] } ?? NSNull()
                        }
                        let e = r.times.endOfSpeech
                        func s(_ d: Date?) -> Any { d.map { seconds($0.timeIntervalSince(e)) } ?? NSNull() }
                        row["final_text_s"] = s(r.times.transcript)
                        row["first_token_s"] = s(r.times.firstToken)
                        row["first_sentence_s"] = s(r.times.firstSentence)
                        row["first_word_s"] = s(r.times.firstAudio)
                        if host != nil { toolTimes(r, into: &row) }
                        if let err = r.error { row["error"] = err }
                        row["voice"] = ["sentences_spoken": speaker.spoken.count, "buffers_played": speaker.playedBuffers,
                                        "buffers_dropped": speaker.droppedBuffers.with { $0 },
                                        "buffers_unplayed": speaker.unplayedBuffers.with { $0 }]
                        row["voice_id"] = speaker.replyVoice ?? NSNull()
                        // A voice-off app (config version 3, voice false) shows its reply instead of speaking it.
                        if let host { row["speaks"] = host.speaks }
                        row["shown_reply"] = shown ?? NSNull()
                        if let stoppedAt {
                            let after = outputLevels.filter { $0.0 > stoppedAt.addingTimeInterval(0.1) }
                            let watched = conversation.model as! WatchedModel
                            row["stop"] = [
                                "stream_ended_s_after_stop": watched.lastEnded.map { seconds($0.timeIntervalSince(stoppedAt)) } ?? NSNull(),
                                "stream_cancelled": watched.lastCancelled,
                                "voice_level_max_0_1_to_0_8_s_after_stop": seconds(after.map(\.1).max() ?? 0),
                                "voice_level_samples_after_stop": after.count,
                                "voice_level_max_before_stop": seconds(outputLevels.filter { $0.0 <= stoppedAt }.map(\.1).max() ?? 0),
                            ] as [String: Any]
                        }
                        log(row)
                        try await Task.sleep(for: .milliseconds(300))
                    }
                    engine.stop()
                    Foundation.exit(0)
                } catch {
                    log(["event": "error", "error": "\(error)"])
                    Foundation.exit(1)
                }
            }
        }
        // AVSpeechSynthesizer and the turn run on the main actor; keep it alive.
        try await Task.sleep(for: .seconds(3600))
    }

    // MARK: - Script

    /// Apps launching, turns and quits, through the same table of instances the app uses: each app has its own
    /// conversation, fresh at its launch, gone at its quit. One JSON line per step and per instance started or ended.
    /// At the end it waits until the last turn is 30 s old, then logs each Claude Code it started that still runs,
    /// with its resident size, so each is measured idle.
    func runScript(_ path: String) async throws {
        let scriptURL = URL(fileURLWithPath: path)
        let steps = try AppScript.parse(String(contentsOf: scriptURL, encoding: .utf8))
        let base = scriptURL.deletingLastPathComponent()
        @Sendable func audioURL(_ a: String) -> String { a.hasPrefix("/") ? a : base.appendingPathComponent(a).path }
        let file = try Resources.modelsFile()
        let row = model.flatMap { file.model($0) } ?? file.model(file.defaultModel)!
        let sttRows = STTCatalog.rows(file)
        let sttRow = sttRows.first { $0.id == (stt ?? file.defaultSTT) } ?? sttRows[0]
        let claudeDir = self.claudeDir.map { URL(fileURLWithPath: $0) }
        let appsFolder = self.appsFolder.map { URL(fileURLWithPath: $0) } ?? HostApp.appsFolder
        try await MainActor.run {
            let engine = AudioEngine()
            let speaker = SpeechOut(audio: engine)
            let engineSTT = STTCatalog.make(sttRow)
            let feeder = FileFeeder(sink: engine.sink)
            let listener = SinkListener(audio: engine, stt: engineSTT, startFrames: { feeder.format }, stopFrames: {})
            let prompt = try Resources.systemPrompt()
            let calls = Locked(0)
            let instances = AppInstances { app in
                CountedModel(base: ModelFactory.make(row, for: app, systemPrompt: prompt, claudeDir: claudeDir) ?? AppleModel(),
                             calls: calls)
            }
            var running: Set<String> = []
            instances.lookup = { HostApp.lookup(bundleID: $0, in: appsFolder) }
            instances.running = { running }
            instances.log = { log(["event": "instance", "line": $0]) }
            let voices = checkVoices()
            voices.log = { log(["event": "voice", "line": $0]) }
            instances.voice = { voices.voice(for: $0) }
            instances.loadVoice = { id in Task { await speaker.warm(id) } }
            let conversation = Conversation(instances: instances, systemPrompt: prompt, listener: listener, speaker: speaker)
            let turns = AppTurns(conversation: conversation)
            turns.configs = { HostApp.configs(in: appsFolder) }
            turns.log = { log(["event": "lookup", "line": $0]) }
            conversation.onState = { s in if s == .thinking { do { try engine.start() } catch { NSLog("Voice: the audio output did not start: \(error.localizedDescription)") } } }
            Task { @MainActor in
                do {
                    let t0 = Date()
                    try await withTimeout(120) { try await engineSTT.prepare() }
                    let plain = voices.voice(for: nil)
                    if let plain { await speaker.warm(plain) }
                    log(["event": "ready", "model": row.id, "stt": sttRow.id, "apps_folder": appsFolder.path,
                         "voice_id": plain ?? NSNull(),
                         "prepare_s": seconds(Date().timeIntervalSince(t0))])
                    instances.reconcile(running: running, reason: .voiceStart)
                    var lastTurn = Date()
                    var turnCount = 0
                    for step in steps {
                        switch step {
                        case .launch(let id):
                            running.insert(id)
                            instances.launched(id)
                            log(["step": "launch", "app": id])
                        case .quit(let id):
                            running.remove(id)
                            instances.reconcile(running: running, reason: .quit)
                            log(["step": "quit", "app": id])
                        case .turn(_, let audio), .talk(let audio):
                            // `turn`: that app comes to the front first, as the Mac's notice says it; `talk`: he
                            // just talks, and the turn goes to the active app or the app he names.
                            var out: [String: Any] = ["step": "talk"]
                            if case .turn(let id, _) = step {
                                turns.activated(id)
                                out = ["step": "turn", "app": id]
                            }
                            try feeder.load(audioURL(audio))
                            var record: TurnRecord?
                            conversation.onTurnEnd = { record = $0 }
                            let callsBefore = calls.with { $0 }
                            await turns.press()
                            try await feeder.playRealTime()
                            await conversation.endTurn()
                            await conversation.waitUntilIdle()
                            turnCount += 1
                            lastTurn = Date()
                            // The turn picked its instance once his words were written down; a named app that is
                            // not open is only said so, in no instance.
                            let instance = turns.route == .notOpen ? nil : conversation.current
                            out["audio"] = (audio as NSString).lastPathComponent
                            out["model"] = row.id
                            out["instance"] = instance.map { $0.id ?? "plain" } ?? NSNull()
                            out["active_app"] = turns.activeApp ?? NSNull()
                            out["route"] = turns.route?.rawValue ?? NSNull()
                            out["model_calls"] = calls.with { $0 } - callsBefore
                            out["transcript"] = record?.said ?? NSNull()
                            out["reply"] = record?.reply ?? NSNull()
                            out["memory"] = instance?.memory.exchanges.map(\.said) ?? []
                            out["folder"] = instance?.app?.folder.path ?? NSNull()
                            out["turn"] = turnCount
                            out["voice"] = ["sentences_spoken": speaker.spoken.count, "buffers_played": speaker.playedBuffers,
                                            "buffers_dropped": speaker.droppedBuffers.with { $0 },
                                        "buffers_unplayed": speaker.unplayedBuffers.with { $0 }]
                            out["voice_id"] = speaker.replyVoice ?? NSNull()
                            if let r = record {
                                out["first_word_s"] = r.times.firstAudio.map { seconds($0.timeIntervalSince(r.times.endOfSpeech)) } ?? NSNull()
                                if !r.toolCalls.isEmpty { toolTimes(r, into: &out) }
                                if let e = r.error { out["error"] = e }
                            }
                            log(out)
                            try await Task.sleep(for: .milliseconds(300))
                        }
                    }
                    log(["event": "done", "turns": turnCount, "apps": instances.apps.keys.sorted()])
                    if row.isClaudeCode {
                        let idle = 30 - Date().timeIntervalSince(lastTurn)
                        if idle > 0 { try await Task.sleep(for: .seconds(idle)) }
                        for p in claudeChildren() {
                            log(["event": "claude_code_idle", "pid": Int(p.pid), "rss_mb": seconds(Double(p.rssKB) / 1024),
                                 "idle_s_since_last_turn": seconds(Date().timeIntervalSince(lastTurn))])
                        }
                    }
                    engine.stop()
                    Foundation.exit(0)
                } catch {
                    log(["event": "error", "error": "\(error)"])
                    Foundation.exit(1)
                }
            }
        }
        try await Task.sleep(for: .seconds(3600))
    }

    /// Each place's voice, as the app keeps it, in voice-check's own defaults, cleared at every start so a run never
    /// reads the last one's picks. The plain conversation starts with the Mac's best voice, standing in for the
    /// pick he made before apps had voices; each app's voice is then picked as in the app.
    /// With `apart`, an app's voice is picked among the Mac's other English voices, never the plain one; with none
    /// installed the check cannot tell them apart, and ends.
    @MainActor
    func checkVoices(apart: Bool = false) -> PlaceVoices {
        let suite = "com.revvu.Voice.voice-check"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        let defaults = UserDefaults(suiteName: suite)!
        let plain = SpeechOut.defaultVoice()?.identifier
        defaults.set(plain, forKey: PlaceVoices.plainKey)
        let pickable = apart
            ? AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") && $0.identifier != plain }.map(\.identifier)
            : SpeechOut.pickerVoices().map(\.id)
        if apart && (plain == nil || pickable.isEmpty) {
            log(["event": "error", "error": "the say check needs two English voices installed, to tell an app's from the plain one"])
            Foundation.exit(1)
        }
        return PlaceVoices(defaults: defaults, candidates: { pickable },
                           resolves: { AVSpeechSynthesisVoice(identifier: $0) != nil },
                           fallback: { SpeechOut.defaultVoice()?.identifier })
    }

    /// This process's Claude Code children and their resident sizes, from ps.
    func claudeChildren() -> [(pid: Int32, rssKB: Int)] {
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-A", "-o", "pid=,ppid=,rss=,comm="]
        let out = Pipe()
        ps.standardOutput = out
        guard (try? ps.run()) != nil else { return [] }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        ps.waitUntilExit()
        let me = getpid()
        return text.split(separator: "\n").compactMap { line in
            let f = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard f.count == 4, let pid = Int32(f[0]), Int32(f[1]) == me, let rss = Int(f[2]),
                  f[3].hasSuffix("claude") else { return nil }
            return (pid, rss)
        }
    }

    /// The --host-app config, decoded as the lookup does; a refused file stops the run with its reason.
    func loadHost() throws -> HostApp? {
        guard let path = self.hostApp else { return nil }
        do {
            return try HostApp.load(URL(fileURLWithPath: path))
        } catch {
            throw ValidationError("host app config: \(error.localizedDescription)")
        }
    }

    /// A turn's tool calls, and its times against "a few seconds at most", from the end of his clip:
    /// direct_s to the first word of an answer whose call ran, split into tool_run_s (the tool's run) and
    /// second_pass_s (the tool's end to the first word).
    func toolTimes(_ r: TurnRecord, into row: inout [String: Any]) {
        let e = r.times.endOfSpeech
        row["tool_calls"] = r.toolCalls.map { c -> [String: Any] in
            var o: [String: Any] = ["tool": c.tool, "args": c.args, "outcome": c.outcome.rawValue]
            if let line = c.line { o["line"] = line }
            if let res = c.result {
                o["exit_status"] = res.status.map { Int($0) } ?? NSNull()
                o["output_length"] = res.forModel.count
                o["run_s"] = seconds(res.seconds)
                o["timed_out"] = res.timedOut
                o["stdout"] = res.stdout
                o["stderr"] = res.stderr
                if let f = res.failure { o["failure"] = f }
            }
            return o
        }
        guard let first = r.times.firstAudio.map({ $0.timeIntervalSince(e) }) else { return }
        let ran = r.toolCalls.contains { $0.outcome != .limited }
        if ran, let start = r.times.toolStart, let end = r.times.toolEnd, let audio = r.times.firstAudio {
            row["direct_s"] = seconds(first)
            row["tool_run_s"] = seconds(end.timeIntervalSince(start))
            row["second_pass_s"] = seconds(audio.timeIntervalSince(end))
        }
    }

    // MARK: - Render

    @MainActor
    func renderState(_ state: String, to out: String) throws {
        let boardsFile = try JSONDecoder().decode(BoardsFile.self, from: Data(contentsOf: URL(fileURLWithPath: boards)))
        guard let board = boardsFile.boards.first(where: { $0.state == state }) else { throw ValidationError("no board for state \(state)") }
        let file = try Resources.modelsFile()
        let row = model.flatMap { file.model($0) } ?? file.model(file.defaultModel)!
        let size = CGSize(width: board.width, height: board.height)
        // V6, and V17: the same picker at the taller board's size, its recommended lines drawn from the models file.
        if state == "menubar-icon" {
            try write(menuBarIconBoard().frame(width: size.width, height: size.height).background(Palette.ground), to: out)
        } else if state == "pill-active-app" {
            try write(pillActiveAppBoard(level: drawnLevel ?? board.levelValue ?? 0)
                .frame(width: size.width, height: size.height, alignment: .top).background(Palette.ground), to: out)
        } else if state == "pill-dictation" {
            try write(pillDictationBoard(level: drawnLevel ?? board.levelValue ?? 0)
                .frame(width: size.width, height: size.height, alignment: .top).background(Palette.ground), to: out)
        } else if state == "pill-attached" {
            try write(pillAttachedBoard().frame(width: size.width, height: size.height, alignment: .top).background(Palette.ground), to: out)
        } else if state == "waveform-embedded" {
            try write(waveformEmbeddedBoard().frame(width: size.width, height: size.height, alignment: .top).background(Palette.ground), to: out)
        } else if state == "text-input" {
            try writeHosted(textInputBoard().frame(width: size.width, height: size.height, alignment: .topLeading), size: size, to: out)
        } else if state == "text-input-in-app" {
            try writeHosted(textInputInAppBoard().frame(width: size.width, height: size.height, alignment: .topLeading), size: size, to: out)
        } else if state == "reply-text" {
            let text = reply ?? "Added milk, eggs and bread. Your list has seven things on it now."
            try write(replyTextBoard(modelName: row.name, text: text).frame(width: size.width, height: size.height, alignment: .top)
                .background(Palette.ground), to: out)
            try write(ReplyText(text: text).padding(20).background(Palette.ground),
                      to: (out as NSString).deletingPathExtension + "-full.png")
        } else if state == "pill" {
            try write(pillBoard(level: drawnLevel ?? board.levelValue ?? 0)
                .frame(width: size.width, height: size.height, alignment: .top).background(Palette.ground), to: out)
        } else if state == "picker" || state == "picker-recommendations" || state == "picker-voices" {
            var data = pickerData(file, chosen: row.id)
            if state == "picker-voices" {
                // V16: the Voice section for a sample app, as the board arranges it: the first voice chosen, the
                // second held by another sample app, the third by the plain conversation, the rest free. The apps'
                // names are the bundled sample configs'; the voices are this Mac's.
                data.voicePlace = "date"
                let ids = data.voices.map(\.id)
                data.chosenVoice = ids.first ?? ""
                if ids.count > 2 { data.voiceHolders = [ids[1]: "cal", ids[2]: PickerData.plainConversation] }
            }
            let full = PickerView(data: data, actions: .none)
            try write(full.frame(width: size.width, height: size.height, alignment: .top).clipped().background(Palette.ground), to: out)
            try write(full, to: (out as NSString).deletingPathExtension + "-full.png")
        } else {
            // V22 and V23: V5 in the wake mode name, and with the line a dropped turn shows.
            let wake: AppTurns.WakeMode? = state == "hands-free-wake" || state == "hands-free-dropped" ? .name : nil
            let handsFree = state == "hands-free" || wake != nil
            // V7: the idle window naming the app it talks to, with the board's sample name.
            let attached = state == "attached"
            let line = attached ? "Brindle" : state == "hands-free-dropped" ? WakeSigns.dropped : nil
            guard let s = handsFree ? .listening : attached ? .idle : TurnState(rawValue: state) else { throw ValidationError("unknown state \(state)") }
            let view = VoiceWindow(state: s, level: drawnLevel ?? board.levelValue ?? 0, modelName: row.name,
                                   line: line,
                                   controls: handsFree ? .handsFree(paused: false, wake: wake) : .talk, animated: false,
                                   pickerOpen: .constant(false), onPress: {}) { EmptyView() }
            try write(view.frame(width: size.width, height: size.height), to: out)
        }
    }

    /// V9's frame around the build's own template images: a light and a dark strip, 480 × 28 each, standing in for
    /// the system's menu bar, four equal cells each, tinted as the system tints a template image (ink on light,
    /// white on dark). The board's row of state names under them is board-only and left blank.
    @MainActor
    func menuBarIconBoard() -> some View {
        func strip(_ fill: Color, _ tint: Color) -> some View {
            HStack(spacing: 0) {
                ForEach([TurnState.idle, .listening, .thinking, .speaking], id: \.self) { s in
                    Image(nsImage: MenuBarIcon(s).image).renderingMode(.template).foregroundStyle(tint)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(width: 480, height: 28)
            .background(fill)
        }
        return VStack(spacing: 12) {
            strip(Palette.controlFill, Palette.ink)
            strip(Palette.ink, .white)
            Color.clear.frame(width: 480, height: 16)
        }
    }

    /// V11's frame around the build's pill: an 800 × 28 strip with the listening icon in a 32-wide slot 120 from
    /// the right, and the pill centred 8 below it. The board's "Default" label is board-only.
    @MainActor
    func pillBoard(level: Double) -> some View { pillStrip(.listening, level: level, appName: nil) }

    /// V15's three strips, 800 × 200 each, 12 apart, with the board's sample names: listening with Brindle the
    /// active app, thinking after he named Calendar, and the plain conversation. The strips' labels are board-only.
    @MainActor
    func pillActiveAppBoard(level: Double) -> some View {
        VStack(spacing: 12) {
            pillStrip(.listening, level: level, appName: "Brindle").frame(height: 200, alignment: .top)
            pillStrip(.thinking, level: 0, appName: "Calendar").frame(height: 200, alignment: .top)
            pillStrip(.listening, level: level, appName: nil).frame(height: 200, alignment: .top)
        }
    }

    /// V19's three strips, 800 × 200 each, 12 apart, each drawn from the app's own rule for that moment
    /// (MenuBarShown): dictating, writing, and the no-permission message with the icon at rest. The strips' labels
    /// are board-only.
    @MainActor
    func pillDictationBoard(level: Double) -> some View {
        VStack(spacing: 12) {
            pillStrip(MenuBarShown(dictation: .recording), level: level).frame(height: 200, alignment: .top)
            pillStrip(MenuBarShown(dictation: .writing), level: 0).frame(height: 200, alignment: .top)
            pillStrip(MenuBarShown(notice: true), level: 0).frame(height: 200, alignment: .top)
        }
    }

    /// V25's levels while he speaks, oldest first: the board's bars.
    static let speakingLevels: [Double] = [0.1, 0.35, 0.6, 0.95, 0.6, 0.95, 0.35, 0.15, 0.0]

    /// V25's four strips, 800 × 200 each, 12 apart, from the app's own rule (MenuBarShown) and pill, with the board's
    /// app name: a take recording while he speaks and while he is quiet, an app drawing its own waveform (no pill),
    /// and the take being written down. The strips' labels are board-only.
    @MainActor
    func pillAttachedBoard() -> some View {
        func strip(_ shown: MenuBarShown, _ levels: [Double]) -> some View {
            pillStrip(icon: shown.icon, pill: ListeningPill(content: shown.pill, level: 0, appName: nil, levels: levels, animated: false),
                      hidden: shown.pill == .hidden)
                .frame(height: 200, alignment: .top)
        }
        return VStack(spacing: 12) {
            strip(MenuBarShown(take: .recording, takeApp: "Kestrel"), Self.speakingLevels)
            strip(MenuBarShown(take: .recording, takeApp: "Kestrel"), Array(repeating: 0, count: 9))
            strip(MenuBarShown(take: .recording, takeApp: "Kestrel", appDrawsWaveform: true), [])
            strip(MenuBarShown(take: .writing, takeApp: "Kestrel"), [])
        }
    }

    /// V26: VoiceWaveform as the pill draws it, then in two sample apps' own colours and sizes, with the board's
    /// parameters. The headings and captions are board-only and left out.
    @MainActor
    func waveformEmbeddedBoard() -> some View {
        let long: [Double] = (0..<48).map { i in
            let x = Double(i)
            return max(0, sin(x / 3.1) * 0.8 + sin(x / 1.3) * 0.2) * (i % 13 < 9 ? 1 : 0)
        }
        return VStack(alignment: .leading, spacing: 48) {
            VoiceWaveform(levels: Self.speakingLevels).frame(width: 34, height: 20)
            HStack(spacing: 20) {
                VoiceWaveform(levels: long, color: Color(red: 0xF2 / 255, green: 0xC1 / 255, blue: 0x4E / 255),
                              bars: 48, barWidth: 3, spacing: 3)
                    .frame(width: 285, height: 40)
                Text("listening…").font(.system(size: 15, design: .monospaced)).foregroundStyle(.white)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(width: 760, height: 64)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(red: 0x18 / 255, green: 0x19 / 255, blue: 0x1D / 255)))
            HStack(spacing: 10) {
                VoiceWaveform(levels: Array(long.prefix(16)), color: Color(red: 0x2E / 255, green: 0x7D / 255, blue: 0x5B / 255), bars: 16)
                    .frame(width: 62, height: 16)
                Text("Recording").font(.system(size: 14)).foregroundStyle(Palette.ink)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(Capsule().fill(Color(red: 0xF6 / 255, green: 0xF6 / 255, blue: 0xF4 / 255)))
            .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
        }
        .padding(.top, 60)
        .padding(.leading, 20)
        .frame(width: 800, alignment: .leading)
    }

    /// V29's pills in the board's places: a row per mode apps may ask for (voice only, tucked, long), a column for mic
    /// off, typing and listening. Mode C, which is not going forward, and the board's words are left out.
    @MainActor
    func textInputBoard() -> some View {
        func pill(_ input: VoiceInput, _ state: VoiceListen.State = .ready, draft: String = "", opened: Bool = false,
                  x: CGFloat, y: CGFloat) -> some View {
            let levels = input == .long ? Self.longLevels : Self.speakingLevels
            return VoicePill(VoiceListen(app: "Kestrel", drawn: state, levels: state == .recording ? levels : []),
                             input: input, draft: draft, opened: opened)
                .offset(x: x, y: y)
        }
        let (rest, typing, listening) = (CGFloat(300), CGFloat(620), CGFloat(940))
        return ZStack(alignment: .topLeading) {
            pill(.none, x: rest, y: 225)
            pill(.none, .recording, x: listening, y: 225)
            pill(.tucked, x: rest, y: 376)
            pill(.tucked, draft: "Add oat milk to the list", opened: true, x: typing, y: 376)
            pill(.tucked, opened: true, x: typing, y: 470)
            pill(.tucked, .recording, x: listening, y: 376)
            pill(.long, x: rest, y: 774)
            pill(.long, draft: "Move the dentist to Thursday afternoon, tell Priya I will be twenty minutes late, and add oat milk to the list",
                 x: typing, y: 774)
            pill(.long, .recording, x: listening, y: 774)
        }
    }

    /// V30's tucked toolbar, the pill in a light app's own colours inside its 36-high capsule, at rest, typing and
    /// listening; above it long text in the board's dark strip and colours, in the place of mode C.
    @MainActor
    func textInputInAppBoard() -> some View {
        func rgb(_ hex: UInt32) -> Color {
            Color(red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
        }
        var dark = VoicePill.Style()
        (dark.color, dark.ground, dark.border, dark.shadow) = (rgb(0xF2C14E), rgb(0x24272C), .clear, .clear)
        (dark.text, dark.placeholder, dark.button, dark.icon) = (rgb(0xF4F4F4), rgb(0x9A9EA6), rgb(0x34383F), rgb(0xF4F4F4))
        var light = VoicePill.Style()
        (light.color, light.ground, light.border, light.shadow) = (rgb(0x2E7D5B), .clear, .clear, .clear)
        (light.text, light.button, light.icon) = (rgb(0x2B2B28), rgb(0xEBEBE7), rgb(0x2B2B28))
        (light.waveformHeight, light.fieldWidth) = (16, 216)

        func strip(_ state: VoiceListen.State, _ label: String) -> some View {
            HStack(spacing: 16) {
                VoicePill(VoiceListen(app: "Kestrel", drawn: state, levels: state == .recording ? Self.longLevels : []),
                          input: .long, draft: "", opened: false, style: dark)
                Text(label).font(.system(size: 13, design: .monospaced)).foregroundStyle(rgb(0xB9BCC2))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(width: 760, height: 64)
            .background(RoundedRectangle(cornerRadius: 10).fill(rgb(0x15171A)))
        }
        func toolbar(_ state: VoiceListen.State, draft: String = "") -> some View {
            VoicePill(VoiceListen(app: "Kestrel", drawn: state, levels: state == .recording ? Self.speakingLevels : []),
                      input: .tucked, draft: draft, opened: !draft.isEmpty, style: light)
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 18, style: .circular).fill(rgb(0xF7F7F5)))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .circular).strokeBorder(rgb(0xE4E4E0), lineWidth: 1))
        }
        return ZStack(alignment: .topLeading) {
            strip(.ready, "mic off").offset(x: 20, y: 58)
            strip(.recording, "listening…").offset(x: 20, y: 130)
            HStack(spacing: 16) {
                toolbar(.ready)
                toolbar(.ready, draft: "Rename this take")
                toolbar(.recording)
            }
            .offset(x: 20, y: 274)
        }
    }

    /// Long's 58 levels, from the heights of V29's bars (3 is silence, 16 is full).
    static let longLevels: [Double] = [
        3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 7, 9, 10, 7, 10, 8, 6, 10, 7, 12, 13, 9, 6, 5, 5, 4, 4, 7, 9, 10, 10, 14, 15, 12,
        8, 6, 8, 8, 12, 8, 6, 8, 9, 7, 11, 8, 13, 9, 7, 5, 5, 5, 8, 6, 6, 5, 6,
    ].map { ($0 - 3) / 13 }

    /// V27: the reply pill under the menu bar, from the app's own rule (MenuBarShown with a shown reply), then the
    /// window at rest showing the same words under the shape. The board's sample app and reply.
    @MainActor
    func replyTextBoard(modelName: String, text: String) -> some View {
        let reply = Conversation.ShownReply(app: "Kestrel", text: text)
        let shown = MenuBarShown(reply: reply)
        return VStack(alignment: .leading, spacing: 12) {
            pillStrip(icon: shown.icon, pill: ListeningPill(content: shown.pill, level: 0, appName: nil, animated: false))
                .frame(height: 200, alignment: .top)
            VoiceWindow(state: .idle, level: 0, modelName: modelName, line: reply.app, reply: reply.text, animated: false,
                        pickerOpen: .constant(false), onPress: {}) { EmptyView() }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.hairline, lineWidth: 1))
                .padding(.horizontal, 20)
        }
        .frame(width: 800, alignment: .leading)
    }

    /// One strip: the menu bar with the state's icon, and the build's pill centred 8 below it.
    @MainActor
    func pillStrip(_ state: TurnState, level: Double, appName: String?) -> some View {
        pillStrip(icon: state, pill: ListeningPill(state: state, level: level, appName: appName, animated: false))
    }

    @MainActor
    func pillStrip(_ shown: MenuBarShown, level: Double) -> some View {
        pillStrip(icon: shown.icon, pill: ListeningPill(content: shown.pill, level: level, appName: nil, animated: false))
    }

    @MainActor
    func pillStrip(icon: TurnState, pill: ListeningPill, hidden: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Image(nsImage: MenuBarIcon(icon).image).renderingMode(.template).foregroundStyle(Palette.ink)
                    .frame(width: 32, height: 28)
            }
            .padding(.trailing, 120)
            .frame(width: 800, height: 28)
            .background(Palette.controlFill)
            pill.padding(.top, ListeningPill.gap).opacity(hidden ? 0 : 1)
            Spacer(minLength: 0)
        }
    }

    @MainActor
    func pickerData(_ file: ModelsFile, chosen: String) -> PickerData {
        // The rows' live state, probed as the app does when the picker opens.
        let probe = Probe(hasKey: { KeyStore.read($0) != nil })
        let box = Locked([String: RowState]())
        let group = DispatchGroup()
        for m in file.models {
            group.enter()
            Task.detached { let s = await probe.state(of: m); box.with { $0[m.id] = s }; group.leave() }
        }
        while group.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let sttRows = STTCatalog.rows(file)
        let voices = SpeechOut.pickerVoices()
        let voice = SpeechOut.defaultVoice()
        return PickerData(models: file.models, states: box.with { $0 }, chosenModel: chosen, recommended: file.recommended,
                          stt: sttRows.map { .init(id: $0.id, label: $0.name) }, chosenSTT: sttRows.first { $0.id == file.defaultSTT }?.id ?? "",
                          voices: voices.map { .init(id: $0.id, label: $0.label) }, chosenVoice: voice?.identifier ?? "",
                          keySaved: false, level: level.flatMap(Level.init(rawValue:)) ?? .clickToTalk)
    }

    @MainActor
    func write(_ view: some View, to path: String) throws {
        let r = ImageRenderer(content: view.environment(\.colorScheme, .light).environment(\.stillRender, true))
        r.scale = 2
        guard let cg = r.cgImage else { throw ValidationError("render failed") }
        try write(NSBitmapImageRep(cgImage: cg), to: path)
    }

    /// Renders through a window that is never shown: ImageRenderer leaves out text fields, which AppKit draws.
    @MainActor
    func writeHosted(_ view: some View, size: CGSize, to path: String) throws {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.background(Palette.ground).environment(\.colorScheme, .light))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        // Drawn upside down, then turned over: Core Graphics measures a shadow's offset from the bitmap's bottom,
        // so drawn upright each shadow would fall upwards.
        let (w, h) = (Int(size.width * 2), Int(size.height * 2))
        func context() -> CGContext? {
            CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        guard let drawn = context(), let turned = context() else { throw ValidationError("render failed") }
        drawn.scaleBy(x: 2, y: 2)
        if !host.isFlipped {
            drawn.translateBy(x: 0, y: size.height)
            drawn.scaleBy(x: 1, y: -1)
        }
        host.displayIgnoringOpacity(host.bounds, in: NSGraphicsContext(cgContext: drawn, flipped: host.isFlipped))
        guard let upsideDown = drawn.makeImage() else { throw ValidationError("render failed") }
        turned.translateBy(x: 0, y: CGFloat(h))
        turned.scaleBy(x: 1, y: -1)
        turned.draw(upsideDown, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let cg = turned.makeImage() else { throw ValidationError("render failed") }
        let rep = NSBitmapImageRep(cgImage: cg)
        try write(rep, to: path)
    }

    @MainActor
    func write(_ rep: NSBitmapImageRep, to path: String) throws {
        guard let png = rep.representation(using: .png, properties: [:]) else { throw ValidationError("png failed") }
        try png.write(to: URL(fileURLWithPath: path))
        log(["rendered": path, "width_px": rep.pixelsWide, "height_px": rep.pixelsHigh])
    }
}

struct BoardsFile: Decodable {
    struct Board: Decodable {
        let id, stem, state: String
        let width, height: Double
        let levelValue: Double?
        enum CodingKeys: String, CodingKey { case id, stem, state, width, height, levelValue = "level_value" }
    }
    let boards: [Board]
}


/// Three decimals, printed as written (a Decimal serializes without binary noise).
func seconds(_ x: Double) -> NSDecimalNumber {
    NSDecimalNumber(string: String(format: "%.3f", x))
}

/// A peak for the log: null for a silent capture, whose peak is minus infinity and no JSON number.
func dbfs(_ x: Double) -> Any {
    x.isFinite ? seconds(x) : NSNull()
}

/// How a hands-free turn ends, for the ready line.
let turnEnd = "silero >= \(SileroVAD.threshold), smart turn asked at \(EndOfSpeech.askAfter) s of quiet (yes above \(SmartTurn.yes)), ended at \(EndOfSpeech.fallback) s anyway"

func log(_ row: [String: Any]) {
    let d = try! JSONSerialization.data(withJSONObject: row, options: [.sortedKeys, .withoutEscapingSlashes])
    print(String(data: d, encoding: .utf8)!)
    fflush(stdout)
}

func withTimeout<T: Sendable>(_ s: Double, _ op: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { g in
        g.addTask { try await op() }
        g.addTask { try await Task.sleep(for: .seconds(s)); throw ModelError("timed out after \(Int(s)) s") }
        let r = try await g.next()!
        g.cancelAll()
        return r
    }
}

/// A stand-in model that replies the same text every turn and calls no tool: it checks what Voice does with a
/// reply (spoken or shown), never what a model says.
struct ScriptedReply: LanguageModel {
    let text: String
    func reply(to messages: [ChatMessage], tools: [ToolSpec]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { c in
            if !text.isEmpty { c.yield(.text(text)) }
            c.finish()
        }
    }
}

/// A listener that hears nothing: a turn or a dictation it starts ends with no words.
@MainActor
final class SilentListener: Listening {
    func begin() async throws {}
    func end() async throws -> String { "" }
    func cancel() {}
}

/// Wraps the model to record when its stream ends and whether it was cancelled (for the scripted Stop), and, per
/// stream, how many pieces still reached the conversation after it ended (the barge-in check).
final class WatchedModel: LanguageModel, @unchecked Sendable {
    struct Stream {
        /// Host seconds.
        var ended: Double?
        var cancelled = false
        var deliveredAfterEnd = 0
    }

    let base: any LanguageModel
    var lastEnded: Date?
    var lastCancelled = false
    private let log = Locked<[Stream]>([])
    var streams: [Stream] { log.with { $0 } }

    init(base: any LanguageModel) { self.base = base }

    func reply(to messages: [ChatMessage], tools: [ToolSpec]) -> AsyncThrowingStream<ModelEvent, Error> {
        lastEnded = nil
        lastCancelled = false
        let index = log.with { $0.append(Stream()); return $0.count - 1 }
        let log = self.log
        let inner = base.reply(to: messages, tools: tools)
        return AsyncThrowingStream { c in
            let task = Task {
                do {
                    for try await p in inner {
                        if case .enqueued = c.yield(p), log.with({ $0[index].ended != nil }) {
                            log.with { $0[index].deliveredAfterEnd += 1 }
                        }
                    }
                    c.finish()
                } catch { c.finish(throwing: error) }
            }
            c.onTermination = { [weak self] reason in
                task.cancel()
                self?.lastEnded = Date()
                let cancelled: Bool
                if case .cancelled = reason { cancelled = true } else { cancelled = false }
                if cancelled { self?.lastCancelled = true }
                log.with { $0[index].ended = hostNow(); $0[index].cancelled = cancelled }
            }
        }
    }
}

/// Counts the model's calls across a script's instances, so a turn's line can say it made none.
final class CountedModel: LanguageModel, @unchecked Sendable {
    let base: any LanguageModel
    let calls: Locked<Int>

    init(base: any LanguageModel, calls: Locked<Int>) {
        self.base = base
        self.calls = calls
    }

    func reply(to messages: [ChatMessage], tools: [ToolSpec]) -> AsyncThrowingStream<ModelEvent, Error> {
        calls.with { $0 += 1 }
        return base.reply(to: messages, tools: tools)
    }
}

/// Now, in host seconds (the audio clock's time base).
func hostNow() -> Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }

/// A wall-clock moment, in host seconds.
func host(of d: Date) -> Double { hostNow() - Date().timeIntervalSince(d) }

/// Plays an audio file into the frame sink in real time, 100 ms at a time, as the microphone would.
@MainActor
final class FileFeeder {
    let sink: FrameSink
    private(set) var format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private var buffer: AVAudioPCMBuffer?

    init(sink: FrameSink) { self.sink = sink }

    func load(_ path: String) throws {
        let f = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
        try f.read(into: b)
        format = f.processingFormat
        buffer = b
    }

    func playRealTime() async throws {
        guard let b = buffer else { return }
        let rate = b.format.sampleRate
        let chunk = Int(rate / 10)
        let start = Date()
        var at = 0
        while at < Int(b.frameLength) {
            let n = min(chunk, Int(b.frameLength) - at)
            let c = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: AVAudioFrameCount(n))!
            c.frameLength = AVAudioFrameCount(n)
            for ch in 0..<Int(b.format.channelCount) {
                c.floatChannelData![ch].update(from: b.floatChannelData![ch] + at, count: n)
            }
            let due = Double(at) / rate - Date().timeIntervalSince(start)
            if due > 0 { try await Task.sleep(for: .seconds(due)) }
            sink.push(c)
            at += n
        }
        let tail = Double(b.frameLength) / rate - Date().timeIntervalSince(start)
        if tail > 0 { try await Task.sleep(for: .seconds(tail)) }
    }
}

/// The microphone, played from files: 100 ms buffers of 16 kHz mono pushed into the frame sink at real-time pace,
/// each when its last sample would have been heard, silence when nothing is queued, as a quiet room gives.
@MainActor
final class LivePump {
    static let rate = 16000.0
    let sink: FrameSink
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private var queue: [Float] = []
    private var pushed = 0
    private var t0 = Date()
    private var t0Host = 0.0
    private var marks: [Int: Double?] = [:]
    private var task: Task<Void, Never>?

    init(sink: FrameSink) { self.sink = sink }

    func start() {
        guard task == nil else { return }
        t0 = Date()
        t0Host = hostNow()
        pushed = 0
        task = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                let due = self.t0.addingTimeInterval(Double(self.pushed + 1600) / Self.rate).timeIntervalSinceNow
                if due > 0 { try? await Task.sleep(for: .seconds(due)) }
                // A stop during the sleep ends the pump here, before a buffer of the next take's queue goes out.
                guard !Task.isCancelled else { return }
                let n = 1600
                let b = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: AVAudioFrameCount(n))!
                b.frameLength = AVAudioFrameCount(n)
                let take = min(n, self.queue.count)
                let ch = b.floatChannelData![0]
                for i in 0..<n { ch[i] = i < take ? self.queue[i] : 0 }
                self.queue.removeFirst(take)
                let now = hostNow()
                for (m, at) in self.marks where at == nil && m >= self.pushed && m < self.pushed + n { self.marks[m] = now }
                self.pushed += n
                self.sink.push(b)
            }
        }
    }

    func stop() { task?.cancel(); task = nil }

    /// Drops the samples still queued.
    func clear() { queue.removeAll() }

    /// Queues samples after anything already queued; returns the index of their first sample on the input clock.
    func enqueue(_ x: [Float]) -> Int {
        let at = pushed + queue.count
        queue += x
        return at
    }

    /// When a moment on the input clock was spoken.
    func wall(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

    /// When a sample was spoken, in host seconds.
    func host(ofSample i: Int) -> Double { t0Host + Double(i) / Self.rate }

    /// Records the host time at which the buffer holding sample `i` enters the sink.
    func mark(_ i: Int) { marks[i] = .some(nil) }
    func marked(_ i: Int) -> Double? { marks[i] ?? nil }

    /// Where the speech in a file starts and ends, and its longest pause inside: 10 ms windows above -60 dBFS.
    static func speech(_ x: [Float]) -> (start: Double, end: Double, longestPause: Double) {
        let w = 160
        var loud: [Int] = []
        for i in stride(from: 0, to: x.count - w, by: w) {
            var sum: Float = 0
            for v in x[i..<(i + w)] { sum += v * v }
            if 20 * log10(max((sum / Float(w)).squareRoot(), 1e-7)) > -60 { loud.append(i / w) }
        }
        guard let first = loud.first, let last = loud.last else { return (0, 0, 0) }
        let gap = zip(loud, loud.dropFirst()).map { $1 - $0 - 1 }.max() ?? 0
        return (Double(first * w) / rate, Double((last + 1) * w) / rate, Double(gap * w) / rate)
    }
}

// MARK: - Device switch

/// The default output device's nominal sample rate, read and set through Core Audio. Changing it posts
/// AVAudioEngineConfigurationChange and stops a running engine, as a headset or another app's pick does.
enum OutputRate {
    struct Record: Codable { var uid: String; var rate: Double }

    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    static func check(_ status: OSStatus, _ what: String) throws {
        if status != noErr { throw ValidationError("\(what) failed: OSStatus \(status)") }
    }

    static func defaultOutput() throws -> AudioDeviceID {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        try check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id), "reading the default output")
        return id
    }

    static func uid(_ device: AudioDeviceID) throws -> String {
        var a = address(kAudioDevicePropertyDeviceUID)
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try check(AudioObjectGetPropertyData(device, &a, 0, nil, &size, &uid), "reading the device UID")
        return (uid?.takeRetainedValue() as String?) ?? ""
    }

    static func device(uid: String) throws -> AudioDeviceID {
        var a = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var cf = uid as CFString
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        try check(withUnsafeMutablePointer(to: &cf) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, UInt32(MemoryLayout<CFString>.size), $0, &size, &id)
        }, "finding the device \(uid)")
        guard id != 0 else { throw ValidationError("no device with UID \(uid)") }
        return id
    }

    static func rate(_ device: AudioDeviceID) throws -> Double {
        var a = address(kAudioDevicePropertyNominalSampleRate)
        var r: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        try check(AudioObjectGetPropertyData(device, &a, 0, nil, &size, &r), "reading the sample rate")
        return r
    }

    static func available(_ device: AudioDeviceID) throws -> [AudioValueRange] {
        var a = address(kAudioDevicePropertyAvailableNominalSampleRates)
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(device, &a, 0, nil, &size), "reading the available rates")
        var ranges = [AudioValueRange](repeating: AudioValueRange(), count: Int(size) / MemoryLayout<AudioValueRange>.size)
        try check(AudioObjectGetPropertyData(device, &a, 0, nil, &size, &ranges), "reading the available rates")
        return ranges
    }

    static func set(_ device: AudioDeviceID, _ rate: Double) throws {
        var a = address(kAudioDevicePropertyNominalSampleRate)
        var r = Float64(rate)
        try check(AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<Float64>.size), &r), "setting the sample rate to \(rate)")
        // The change lands asynchronously; wait until the device reports it.
        let deadline = Date().addingTimeInterval(3)
        while try self.rate(device) != rate, Date() < deadline { usleep(20_000) }
        guard try self.rate(device) == rate else { throw ValidationError("the sample rate stayed at \(try self.rate(device)), not \(rate)") }
    }

    static func restore(from path: String) throws {
        let r = try JSONDecoder().decode(Record.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        let d = try device(uid: r.uid)
        try set(d, r.rate)
        log(["event": "restored", "uid": r.uid, "rate": r.rate, "now": try rate(d)])
    }
}

extension VoiceCheck {
    /// Two runs through the app's own AudioEngine and SpeechOut, three sentences each. Running: A plays, the speakers'
    /// rate changes while it does, then start() as at a turn, B, the rate goes back, C. Idle: A, stop() as the idle
    /// state does, the switch, start(), B, back, C. One JSON line per run: per sentence, the player's buffers with
    /// sound and whether say finished within 10 s; notifications; restarts; notification to restart done.
    /// The rate is restored on exit, SIGINT and SIGTERM; --restore-output restores it after a kill.
    @MainActor
    func runDeviceSwitch() async throws {
        let device = try OutputRate.defaultOutput()
        let uid = try OutputRate.uid(device)
        let from = try OutputRate.rate(device)
        let to: Double = from == 48000 ? 44100 : 48000
        guard try OutputRate.available(device).contains(where: { $0.mMinimum <= to && to <= $0.mMaximum }) else {
            throw ValidationError("the default output \(uid) does not offer \(Int(to)) Hz")
        }
        try JSONEncoder().encode(OutputRate.Record(uid: uid, rate: from)).write(to: URL(fileURLWithPath: original))
        log(["event": "original", "uid": uid, "rate": from, "switch_to": to, "recorded": original])
        let restore: @Sendable () -> Void = {
            do { try OutputRate.set(device, from) } catch { log(["event": "restore_failed", "error": "\(error)"]) }
        }
        var sources: [DispatchSourceSignal] = []
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let s = DispatchSource.makeSignalSource(signal: sig, queue: .global())
            s.setEventHandler { restore(); log(["event": "signal", "signal": sig]); Foundation.exit(2) }
            s.resume()
            sources.append(s)
        }
        defer { restore(); log(["event": "restored", "rate": (try? OutputRate.rate(device)) ?? 0]); sources.forEach { $0.cancel() } }

        for running in [true, false] {
            log(try await deviceSwitchRun(running: running, device: device, from: from, to: to))
        }
    }

    @MainActor
    func deviceSwitchRun(running: Bool, device: AudioDeviceID, from: Double, to: Double) async throws -> [String: Any] {
        let audio = AudioEngine()
        let speaker = SpeechOut(audio: audio)
        speaker.voice = SpeechOut.defaultVoice()
        await speaker.warm(voice: speaker.voice)
        let notifications = Locked(0)
        let obs = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: audio.engine,
                                                         queue: nil) { _ in notifications.with { $0 += 1 } }
        defer { NotificationCenter.default.removeObserver(obs) }
        var sounding = 0
        audio.onOutputLevel = { if $0 > 0 { sounding += 1 } }
        var sentences: [[String: Any]] = []
        var switches: [[String: Any]] = []

        /// Speaks one sentence; `during` runs once its voice has started.
        func speak(_ name: String, _ text: String, during: (() async throws -> Void)? = nil) async throws {
            speaker.reset()
            sounding = 0
            speaker.say(text, voice: nil)
            if let during {
                let until = Date().addingTimeInterval(5)
                while speaker.playedBuffers == 0, Date() < until { try await Task.sleep(for: .milliseconds(10)) }
                try await Task.sleep(for: .milliseconds(300))
                try await during()
            }
            let t0 = Date()
            let finished = Locked(false)
            let waiter = Task { @MainActor in await speaker.finish(); finished.with { $0 = true } }
            while !finished.with({ $0 }), Date().timeIntervalSince(t0) < 10 { try await Task.sleep(for: .milliseconds(20)) }
            waiter.cancel()
            try await Task.sleep(for: .milliseconds(200))  // the tap's last levels reach main
            sentences.append(["sentence": name, "buffers_with_sound": sounding, "finished": finished.with { $0 },
                              "spoken": speaker.spoken.count, "buffers_unplayed": speaker.unplayedBuffers.with { $0 },
                              "wait_s": seconds(Date().timeIntervalSince(t0))])
        }

        /// Sets the rate, then waits for the restart (up to 3 s; at least 1 s).
        func flip(_ rate: Double) async throws {
            let before = restartCount(audio), t0 = Date()
            try OutputRate.set(device, rate)
            while restartCount(audio) == before, Date().timeIntervalSince(t0) < 3 { try await Task.sleep(for: .milliseconds(20)) }
            if Date().timeIntervalSince(t0) < 1 { try await Task.sleep(for: .seconds(1) - .seconds(Date().timeIntervalSince(t0))) }
            var s: [String: Any] = ["to": rate, "restarted": restartCount(audio) > before, "engine_running": audio.engine.isRunning,
                                    "player_playing": audio.player.isPlaying]
            if let t = restartTime(audio) { s["notification_to_restart_s"] = seconds(t) }
            switches.append(s)
        }

        try audio.start()
        if running {
            try await speak("A", "This is the first sentence, which keeps playing while the speakers change underneath it.") {
                try await flip(to)
            }
            try audio.start()  // as the app does at a turn
        } else {
            try await speak("A", "This is the first sentence, spoken before the switch.")
            audio.stop()  // as entered(.idle) does
            try await flip(to)
            try audio.start()
        }
        try await speak("B", "This is the second sentence, after the switch.")
        try await flip(from)
        try await speak("C", "This is the third sentence, after the switch back.")
        audio.stop()
        return ["event": "device_switch", "run": running ? "running" : "idle", "sentences": sentences, "switches": switches,
                "notifications": notifications.with { $0 }, "restarts": restartCount(audio)]
    }

    /// The engine's restarts after a device change (on main, before the fix, there are none).
    @MainActor func restartCount(_ audio: AudioEngine) -> Int { audio.restarts }
    /// Seconds from the last device change's notification to its restart done, if it restarted.
    @MainActor func restartTime(_ audio: AudioEngine) -> Double? {
        audio.lastDeviceChange.flatMap { c in
            if case .restartOutput = c.step { return c.done.timeIntervalSince(c.notified) }
            if case .restartMicrophone = c.step { return c.done.timeIntervalSince(c.notified) }
            return nil
        }
    }
}
