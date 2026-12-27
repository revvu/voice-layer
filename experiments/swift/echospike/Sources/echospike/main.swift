// echospike: the speech-out path level 1 ships, and whether echo cancellation can run here.
//
//   echospike [--out ../raw/voice-start.jsonl]   (run from experiments/)
//
// 1. Lists audio input devices (the server's lid is closed, so its built-in microphone is cut off).
// 2. Builds one AVAudioEngine with an AVAudioPlayerNode fed by AVSpeechSynthesizer.write buffers.
// 3. Turns on voice processing (inputNode.setVoiceProcessingEnabled(true)) on that engine, so the
//    canceller would hear the app's own voice, and records whether it enables.
// 4. Times, for the first sentence of each of the 16 single turns, write() -> first buffer scheduled
//    on the playing player node, and speak() -> didStart, with a resident, warmed synthesizer.

import AVFoundation
import CoreAudio
import Foundation

setvbuf(stdout, nil, _IONBF, 0)
let here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
let outPath = CommandLine.arguments.firstIndex(of: "--out").map { CommandLine.arguments[$0 + 1] } ?? "raw/voice-start.jsonl"
let date = ISO8601DateFormatter().string(from: Date())
var rows: [[String: Any]] = []

func emit(_ row: [String: Any]) {
    var r = row
    r["date"] = date
    rows.append(r)
    let d = try! JSONSerialization.data(withJSONObject: r, options: [.sortedKeys])
    print(String(data: d, encoding: .utf8)!)
}

// MARK: 1. Input devices

func inputDevices() -> [String] {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                          mScope: kAudioObjectPropertyScopeGlobal,
                                          mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size)
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids)
    var names: [String] = []
    for id in ids {
        var streamsAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                     mScope: kAudioDevicePropertyScopeInput,
                                                     mElement: kAudioObjectPropertyElementMain)
        var ssize: UInt32 = 0
        AudioObjectGetPropertyDataSize(id, &streamsAddr, 0, nil, &ssize)
        guard ssize > 0 else { continue }
        var nameAddr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                  mScope: kAudioObjectPropertyScopeGlobal,
                                                  mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var nsize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        AudioObjectGetPropertyData(id, &nameAddr, 0, nil, &nsize, &name)
        names.append((name?.takeRetainedValue() as String?) ?? "device \(id)")
    }
    return names
}
let inputs = inputDevices()
emit(["check": "input_devices", "devices": inputs, "count": inputs.count])
emit(["check": "mic_authorization", "status": "\(AVCaptureDevice.authorizationStatus(for: .audio).rawValue)",
      "note": "0 notDetermined, 1 restricted, 2 denied, 3 authorized"])

// MARK: 2-3. One engine: player node for the voice, voice processing on the input

let engine = AVAudioEngine()
let player = AVAudioPlayerNode()
engine.attach(player)
let synth = AVSpeechSynthesizer()
let voice = AVSpeechSynthesisVoice.speechVoices()
    .filter { $0.language == "en-US" }
    .max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: "en-US")!
emit(["check": "voice", "name": voice.name, "identifier": voice.identifier, "quality": voice.quality.rawValue])

var vpEnabled = false
var vpError: String? = nil
let skipVP = CommandLine.arguments.contains("--skip-voice-processing")
if skipVP {
    vpError = "skipped (--skip-voice-processing)"
} else {
    emit(["check": "voice_processing_attempt", "note": "calling setVoiceProcessingEnabled(true)"])
}
if !skipVP { do {
    try engine.inputNode.setVoiceProcessingEnabled(true)
    vpEnabled = engine.inputNode.isVoiceProcessingEnabled
} catch {
    vpError = "\(error)"
} }
emit(["check": "voice_processing", "enabled": vpEnabled, "error": vpError as Any,
      "input_format": skipVP ? "not touched" : "\(engine.inputNode.inputFormat(forBus: 0))"])

// The synthesizer's buffer format, from one throwaway write.
func firstBufferFormat() async -> AVAudioFormat {
    await withCheckedContinuation { cont in
        var done = false
        synth.write(AVSpeechUtterance(string: "Hi.")) { buf in
            if !done, let pcm = buf as? AVAudioPCMBuffer { done = true; cont.resume(returning: pcm.format) }
        }
    }
}
func runTimings() async throws {
    let format = await firstBufferFormat()
    engine.connect(player, to: engine.mainMixerNode, format: format)
    var engineError: String? = nil
    do { try engine.start(); player.play() } catch { engineError = "\(error)" }
    emit(["check": "engine_start", "running": engine.isRunning, "error": engineError as Any,
          "output_presentation_latency_s": engine.outputNode.presentationLatency,
          "buffer_format": "\(format)"])

    // MARK: 4. Start times

    struct Single: Decodable { let id: String; let text: String }
    struct Prompts: Decodable { let single: [Single] }
    let prompts = try JSONDecoder().decode(Prompts.self, from: Data(contentsOf: here.appendingPathComponent("prompts.json")))
    func firstSentence(_ s: String) -> String {
        if let r = s.range(of: #"^.*?[.!?](\s|$)"#, options: .regularExpression) { return String(s[r]).trimmingCharacters(in: .whitespaces) }
        return s
    }

    func utterance(_ s: String) -> AVSpeechUtterance {
        let u = AVSpeechUtterance(string: s)
        u.voice = voice
        return u
    }

    /// write() -> first non-empty buffer scheduled on the playing player node.
    func timeWrite(_ text: String) async -> Double {
        await withCheckedContinuation { cont in
            let start = Date()
            var first = true
            synth.write(utterance(text)) { buf in
                guard let pcm = buf as? AVAudioPCMBuffer, pcm.frameLength > 0 else { return }
                player.scheduleBuffer(pcm, completionHandler: nil)
                if first { first = false; cont.resume(returning: Date().timeIntervalSince(start)) }
            }
        }
    }

    final class StartWatch: NSObject, AVSpeechSynthesizerDelegate {
        var onStart: (() -> Void)?
        var onFinish: (() -> Void)?
        func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) { onStart?() }
        func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { onFinish?() }
    }
    let speaker = AVSpeechSynthesizer()
    let watch = StartWatch()
    speaker.delegate = watch

    /// speak() -> didStart, then wait for it to finish.
    func timeSpeak(_ text: String) async -> Double {
        await withCheckedContinuation { cont in
            let start = Date()
            var started: Double = 0
            watch.onStart = { started = Date().timeIntervalSince(start) }
            watch.onFinish = { cont.resume(returning: started) }
            speaker.speak(utterance(text))
        }
    }

    // Warm both paths with a short utterance, as Reading for Nerds does.
    _ = await timeWrite("Hi.")
    _ = await timeSpeak("Hi.")

    for s in prompts.single {
        let sentence = firstSentence(s.text)
        let w = await timeWrite(sentence)
        try? await Task.sleep(for: .milliseconds(300))
        emit(["check": "start_time", "path": "write_player", "prompt_id": s.id, "text": sentence, "start_s": w])
        let sp = await timeSpeak(sentence)
        emit(["check": "start_time", "path": "speak", "prompt_id": s.id, "text": sentence, "start_s": sp])
    }
    player.stop()
    engine.stop()

    let url = URL(fileURLWithPath: outPath, relativeTo: here)
    let lines = rows.map { String(data: try! JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]), encoding: .utf8)! }
    try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
}

// AVSpeechSynthesizer delivers its callbacks through the main run loop, so spin it.
Task {
    do { try await runTimings() } catch { print("error: \(error)") }
    exit(0)
}
CFRunLoopRun()
