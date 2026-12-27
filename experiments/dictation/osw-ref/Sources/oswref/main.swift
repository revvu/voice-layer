// oswref: transcribe every clip in a clips.json through OpenSuperWhisper's public
// TranscriptionService.shared.transcribeAudio(url:settings:), the path its app takes for a dictation.
// The bench is only a host: it installs the core's configuration (preferences, storage, settings) as the app's
// AppCore.install() does, with the engine and model read from the command line. No OpenSuperWhisper code changes.
//
// Run from experiments/:
//   dictation/osw-ref/.build/release/oswref --clips dictation/clips.json --audio dictation/audio \
//       --engine fluidaudio --model v3 --settings found --out dictation/raw/osw.jsonl [--only CLIP]
// One JSON line per clip: ts, side, model, steps, clip_id, ref, hyp, latency_s (or error).
// Latency: the call to transcribeAudio until its text returns, warm (one discarded pass first).

import Foundation
import OpenSuperWhisperCore

setvbuf(stdout, nil, _IONBF, 0)

let argv = Array(CommandLine.arguments.dropFirst())
func opt(_ n: String) -> String? {
    argv.firstIndex(of: "--" + n).flatMap { $0 + 1 < argv.count ? argv[$0 + 1] : nil }
}
let here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
let clipsURL = URL(fileURLWithPath: opt("clips") ?? "dictation/clips.json", relativeTo: here)
let audioDir = URL(fileURLWithPath: opt("audio") ?? "dictation/audio", relativeTo: here)
let engine = opt("engine") ?? "fluidaudio"
let modelVersion = opt("model") ?? "v3"
let settingsSource = opt("settings") ?? "assumed"
let only = opt("only")
let outURL = URL(fileURLWithPath: opt("out") ?? "dictation/raw/osw.jsonl", relativeTo: here)

struct Clip: Decodable { let id, file, text: String }
struct Clips: Decodable { let clips: [Clip] }

/// The host's preferences: the engine and model under test, every opt-in feature off (custom dictionary and
/// its boosting, AI clean-up, remote server and its fallback, history).
final class BenchPreferences: CorePreferences, @unchecked Sendable {
    var selectedEngine: String
    var selectedWhisperModelPath: String? = nil
    var selectedModelPath: String? { nil }
    var fluidAudioModelVersion: String
    var unloadWhisperModelWhenIdle = false
    var customDictionaryEnabled = false
    var customDictionaryBoostEnabled = false
    var customDictionaryEntries: [CustomDictionaryEntry] = []
    var remoteServerURL = ""
    var remoteServerModel = ""
    var remoteServerAPIKey: String? = nil
    var remoteServerTimeoutEnabled = true
    var remoteServerTimeoutSeconds: Double = 60
    var cachedRemoteModels: [String] = []
    var remoteFallbackEnabled = false
    var remoteFallbackModel: DictationModelOption? = nil
    var saveTranscriptionHistory = false
    var retentionMaxCountEnabled = false
    var retentionMaxCount = 100
    var retentionMaxAgeEnabled = false
    var retentionMaxAgeValue = 30
    var retentionMaxAgeUnit = "days"
    var aiBackend = "ollama"
    var aiRemoteEndpoint = ""
    var aiRemoteModel = ""
    var aiRemoteAPIKey: String? = nil
    var aiRemoteDisableReasoning: Bool? = nil
    var aiOllamaEndpoint = ""
    var aiOllamaModel = ""
    var aiOllamaDisableThinking: Bool? = nil
    var aiPostProcessingEnabled = false
    var appContextFormattingEnabled = false
    var appContextProfiles: [AppContextProfile] = []
    var perAppDisabledBundleIDs: [String] = []
    var aiPostProcessingPrompt = ""
    var aiPostProcessingClosing = ""
    var aiPostProcessingTranslation = ""
    var aiSpokenFormattingEnabled = false
    var builtInModelFileName = ""
    var unloadBuiltInModelWhenIdle = true

    init(engine: String, model: String) {
        selectedEngine = engine
        fluidAudioModelVersion = model
    }
}

/// The app's settings for an English dictation with no dictionary, no prompt and no surrounding text.
@MainActor func settings() -> TranscriptionSettings {
    TranscriptionSettings(selectedLanguage: "en", translateToEnglish: false, suppressBlankAudio: true,
                          showTimestamps: false, temperature: 0, noSpeechThreshold: 0.6, initialPrompt: "",
                          useBeamSearch: false, beamSize: 5, useAsianAutocorrect: false,
                          customDictionaryEnabled: false, customDictionaryBoostEnabled: false,
                          customDictionaryEntries: [], useSurroundingTextAsContext: false)
}

let prefs = BenchPreferences(engine: engine, model: modelVersion)
let storage = FileManager.default.temporaryDirectory.appendingPathComponent("oswref-\(ProcessInfo.processInfo.processIdentifier)")
try? FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
CoreConfiguration.install(CoreConfiguration(preferences: { prefs }, storageRoot: { storage }, vadModelPath: { nil },
                                            makeSettings: { settings() }, confirmEnableHistory: { false }))

let iso = ISO8601DateFormatter()
if !FileManager.default.fileExists(atPath: outURL.path) { FileManager.default.createFile(atPath: outURL.path, contents: nil) }
let out = try! FileHandle(forWritingTo: outURL)
out.seekToEndOfFile()
func emit(_ row: [String: Any]) {
    var r = row
    r["ts"] = iso.string(from: Date())
    r["side"] = "osw"
    r["model"] = "parakeet-\(modelVersion == "ultra" ? "ultra" : "tdt-0.6b-" + modelVersion)"
    r["steps"] = "OpenSuperWhisper v0.15.5 TranscriptionService (its own edge steps)"
    r["engine"] = engine
    r["settings"] = settingsSource
    let d = try! JSONSerialization.data(withJSONObject: r, options: [.sortedKeys])
    out.write(d + Data("\n".utf8))
    print(String(data: d, encoding: .utf8)!.prefix(300))
}

@MainActor func run() async {
    let all = try! JSONDecoder().decode(Clips.self, from: Data(contentsOf: clipsURL)).clips
    let clips = all.filter { only == nil || $0.id == only }
    let service = TranscriptionService.shared
    let s = settings()
    do {
        _ = try await service.transcribeAudio(url: audioDir.appendingPathComponent(clips[0].file), settings: s)  // warm
    } catch {
        emit(["error": "warm-up failed: \(error)"])
        return
    }
    for clip in clips {
        let url = audioDir.appendingPathComponent(clip.file)
        let t = Date()
        do {
            let text = try await service.transcribeAudio(url: url, settings: s)
            emit(["clip_id": clip.id, "ref": clip.text, "hyp": text, "latency_s": Date().timeIntervalSince(t)])
        } catch {
            emit(["clip_id": clip.id, "error": "\(error)"])
        }
    }
}

Task { @MainActor in
    await run()
    try? out.close()
    exit(0)
}
RunLoop.main.run()
