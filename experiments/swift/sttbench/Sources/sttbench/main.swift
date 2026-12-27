// sttbench: speech-to-text and end-of-speech bench over experiments/audio/clips.json.
//
// Build:  make -C swift/sttbench            (a signed .app: Apple's recognisers refuse a bare binary)
// Run from experiments/:
//   swift/sttbench/.build/sttbench.app/Contents/MacOS/sttbench <engine> [--model M] [--only CLIP] [--out raw/stt.jsonl]
// Engines (speech to text, one JSON line per clip):
//   speechanalyzer   SpeechAnalyzer + SpeechTranscriber, fed in real time (100 ms chunks); latency is
//                    end of audio -> final text; also the time to the first partial result.
//   sfspeech         SFSpeechRecognizer, requiresOnDeviceRecognition, fed in real time.
//   whisperkit       WhisperKit --model openai_whisper-tiny.en (etc.), whole clip after the audio ends.
//   parakeet         Parakeet TDT 0.6B through FluidAudio, whole clip after the audio ends.
//                    --version v2|v3|ultra picks the model (default v2, the conversation loop's);
//                    --edge-steps applies OpenSuperWhisper's two dictation steps first, as its
//                    FluidAudioEngine.samplesIfNeeded does: QuietClipGain lifts a too-quiet clip, then
//                    ClipEdgePadding adds 0.3 s of silence before and 0.8 s after (both copied, MIT).
// Clip set: --clips FILE (default audio/clips.json), audio files beside it in --audio DIR (default audio).
// --side NAME adds a side field to every row (experiments/dictation reads it).
// End of speech (one JSON line per clip, raw/eos.jsonl):
//   eos-detector     Apple's SpeechDetector, fed in real time: when it reports speech has stopped.
//   eos-silero       Silero VAD through FluidAudio, streaming 256 ms chunks: its speech-end event.
//   eos-analyzer     When SpeechTranscriber's last result turns final, fed in real time, no finalize call.
//   --silence S      eos-silero only: minimum silence before an end (default 0.75 s).
//   --pad S          append S seconds of silence to each clip (end-of-speech runs use --pad 2, so 3 s after speech).
// Every transcription has a 60 s timeout.

import AVFoundation
import FluidAudio
import Foundation
import Speech
import WhisperKit

setvbuf(stdout, nil, _IONBF, 0)

// MARK: - Arguments and clips

var argv = Array(CommandLine.arguments.dropFirst())
let engine = argv.first ?? ""
func opt(_ n: String) -> String? {
    argv.firstIndex(of: "--" + n).flatMap { $0 + 1 < argv.count ? argv[$0 + 1] : nil }
}
let here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
let audioDir = here.appendingPathComponent(opt("audio") ?? "audio")
let clipsURL = opt("clips").map { URL(fileURLWithPath: $0, relativeTo: here) } ?? audioDir.appendingPathComponent("clips.json")
let edgeSteps = argv.contains("--edge-steps")
let only = opt("only")
let kinds = (opt("kinds") ?? "").split(separator: ",").map(String.init)
let date = ISO8601DateFormatter().string(from: Date())
let chunkS = 0.1
let sampleRate = 16000.0
let padS = Double(opt("pad") ?? "0") ?? 0

struct Clip: Decodable {
    let id, file, text, voice, kind: String
    let end_s, duration_s: Double
    let pause_at_s, pause_s: Double?
}
struct Clips: Decodable { let clips: [Clip] }
let allClips = try! JSONDecoder().decode(Clips.self, from: Data(contentsOf: clipsURL)).clips
let clips = allClips.filter { (only == nil || $0.id == only) && (kinds.isEmpty || kinds.contains($0.kind)) }

func samples(_ clip: Clip) -> [Float] {
    let f = try! AVAudioFile(forReading: audioDir.appendingPathComponent(clip.file))
    let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
    try! f.read(into: buf)
    // --pad S appends S seconds of digital silence (end-of-speech runs: the clips carry only 1 s after speech).
    return Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))
        + [Float](repeating: 0, count: Int(padS * sampleRate))
}

let floatFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
func buffer(_ x: ArraySlice<Float>, format: AVAudioFormat = floatFormat) -> AVAudioPCMBuffer {
    let b = AVAudioPCMBuffer(pcmFormat: floatFormat, frameCapacity: AVAudioFrameCount(x.count))!
    b.frameLength = AVAudioFrameCount(x.count)
    x.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
    if format == floatFormat { return b }
    let conv = AVAudioConverter(from: floatFormat, to: format)!
    let ratio = format.sampleRate / sampleRate
    let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(x.count) * ratio) + 32)!
    var fed = false
    var err: NSError?
    conv.convert(to: out, error: &err) { _, status in
        if fed { status.pointee = .noDataNow; return nil }
        fed = true
        status.pointee = .haveData
        return b
    }
    return out
}

/// Real-time chunks: (offset seconds, buffer).
func chunks(_ x: [Float], format: AVAudioFormat = floatFormat) -> [(Double, AVAudioPCMBuffer)] {
    let n = Int(chunkS * sampleRate)
    return stride(from: 0, to: x.count, by: n).map { i in
        (Double(i) / sampleRate, buffer(x[i..<min(i + n, x.count)], format: format))
    }
}

// MARK: - Output

let outURL = URL(fileURLWithPath: opt("out") ?? (engine.hasPrefix("eos") ? "raw/eos.jsonl" : "raw/stt.jsonl"), relativeTo: here)
if !FileManager.default.fileExists(atPath: outURL.path) { FileManager.default.createFile(atPath: outURL.path, contents: nil) }
let out = try! FileHandle(forWritingTo: outURL)
out.seekToEndOfFile()
func emit(_ row: [String: Any]) {
    var r = row
    r["date"] = date
    r["ts"] = ISO8601DateFormatter().string(from: Date())  // when this row was written, UTC
    if let side = opt("side") { r["side"] = side }  // --side NAME labels the rows (experiments/dictation)
    let d = try! JSONSerialization.data(withJSONObject: r, options: [.sortedKeys])
    out.write(d + Data("\n".utf8))
    print(String(data: d, encoding: .utf8)!.prefix(300))
}

func withTimeout<T: Sendable>(_ s: Double, _ op: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { g in
        g.addTask { try await op() }
        g.addTask { try await Task.sleep(for: .seconds(s)); throw NSError(domain: "timeout", code: 1, userInfo: [NSLocalizedDescriptionKey: "timed out after \(Int(s)) s"]) }
        let r = try await g.next()!
        g.cancelAll()
        return r
    }
}

final class Box<T>: @unchecked Sendable { var v: T; init(_ v: T) { self.v = v } }

// MARK: - SpeechAnalyzer

let locale = Locale(identifier: "en-US")

func ensureAssets(_ modules: [any SpeechModule]) async throws {
    if let req = try await AssetInventory.assetInstallationRequest(supporting: modules) {
        print("installing speech assets")
        try await req.downloadAndInstall()
    }
}

/// Feeds a clip in real time. Returns wall times relative to the feed start.
func runAnalyzer(_ x: [Float], finalize: Bool) async throws -> (text: String, firstPartial: Double?, lastFinal: Double?, latency: Double?) {
    let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
    try await ensureAssets([transcriber])
    let fmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) ?? floatFormat
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    try await analyzer.prepareToAnalyze(in: fmt)
    let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
    let start = Date()
    let firstPartial = Box<Double?>(nil), lastFinal = Box<Double?>(nil), text = Box(""), finalAt = Box<Date?>(nil)
    let reader = Task {
        for try await r in transcriber.results {
            let t = Date().timeIntervalSince(start)
            if firstPartial.v == nil, !r.text.characters.isEmpty { firstPartial.v = t }
            if r.isFinal {
                text.v += String(r.text.characters)
                lastFinal.v = t
                finalAt.v = Date()
            }
        }
    }
    try await analyzer.start(inputSequence: stream)
    for (offset, b) in chunks(x, format: fmt) {
        let wait = offset - Date().timeIntervalSince(start)
        if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
        cont.yield(AnalyzerInput(buffer: b))
    }
    let tail = Double(x.count) / sampleRate - Date().timeIntervalSince(start)
    if tail > 0 { try await Task.sleep(for: .seconds(tail)) }
    let endOfAudio = Date()
    cont.finish()
    if finalize {
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        _ = try await reader.value
        let latency = finalAt.v.map { max(0, $0.timeIntervalSince(endOfAudio)) }
        return (text.v, firstPartial.v, lastFinal.v, latency)
    } else {
        await analyzer.cancelAndFinishNow()
        reader.cancel()
        return (text.v, firstPartial.v, lastFinal.v, nil)
    }
}

// MARK: - SFSpeechRecognizer

func runSFSpeech(_ x: [Float]) async throws -> (String, Double) {
    let rec = SFSpeechRecognizer(locale: locale)!
    guard rec.supportsOnDeviceRecognition else { throw NSError(domain: "sfspeech", code: 1, userInfo: [NSLocalizedDescriptionKey: "on-device recognition unsupported"]) }
    let req = SFSpeechAudioBufferRecognitionRequest()
    req.requiresOnDeviceRecognition = true
    req.shouldReportPartialResults = false
    let start = Date()
    let endOfAudio = Box<Date?>(nil)
    let result: String = try await withCheckedThrowingContinuation { c in
        let done = Box(false)
        rec.recognitionTask(with: req) { r, e in
            if done.v { return }
            if let e { done.v = true; c.resume(throwing: e); return }
            if let r, r.isFinal { done.v = true; c.resume(returning: r.bestTranscription.formattedString) }
        }
        Task {
            for (offset, b) in chunks(x) {
                let wait = offset - Date().timeIntervalSince(start)
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                req.append(b)
            }
            let tail = Double(x.count) / sampleRate - Date().timeIntervalSince(start)
            if tail > 0 { try? await Task.sleep(for: .seconds(tail)) }
            endOfAudio.v = Date()
            req.endAudio()
        }
    }
    return (result, Date().timeIntervalSince(endOfAudio.v ?? Date()))
}

// MARK: - Main

func main() async {
    switch engine {
    case "speechanalyzer", "eos-analyzer":
        let isEOS = engine == "eos-analyzer"
        for clip in clips {
            do {
                let x = samples(clip)
                let r = try await withTimeout(60) { try await runAnalyzer(x, finalize: !isEOS) }
                if isEOS {
                    let detected = r.lastFinal
                    emit(["method": "speechanalyzer-final", "param": "volatile results, no finalize call", "clip_id": clip.id, "kind": clip.kind,
                          "end_s": clip.end_s, "detected_s": detected as Any, "delay_s": detected.map { $0 - clip.end_s } as Any,
                          "text": r.text, "feed": "real time, 100 ms chunks", "pad_s": padS])
                } else {
                    emit(["engine": "speechanalyzer", "model": NSNull(), "clip_id": clip.id, "kind": clip.kind, "ref": clip.text, "hyp": r.text,
                          "latency_s": r.latency as Any, "first_partial_s": r.firstPartial as Any,
                          "feed": "real time, 100 ms chunks; latency = end of audio to last final result after finalizeAndFinishThroughEndOfInput"])
                }
            } catch {
                emit(["engine": engine, "clip_id": clip.id, "error": "\(error)"])
            }
        }
    case "sfspeech":
        // The permission prompt needs someone at the screen; on the server nobody can answer it.
        let current = SFSpeechRecognizer.authorizationStatus()
        let status: SFSpeechRecognizerAuthorizationStatus
        do {
            status = try await withTimeout(30) {
                await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
            }
        } catch {
            emit(["engine": "sfspeech", "model": NSNull(), "error": "requestAuthorization did not return within 30 s (status before: \(current.rawValue), notDetermined = 0): the speech-recognition permission prompt was never answered"])
            break
        }
        print("authorization: \(status.rawValue) (0 notDetermined, 1 denied, 2 restricted, 3 authorized)")
        for clip in clips {
            do {
                let x = samples(clip)
                let (hyp, latency) = try await withTimeout(60) { try await runSFSpeech(x) }
                emit(["engine": "sfspeech", "model": NSNull(), "clip_id": clip.id, "kind": clip.kind, "ref": clip.text, "hyp": hyp, "latency_s": latency,
                      "feed": "real time, 100 ms chunks; latency = endAudio to final result"])
            } catch {
                emit(["engine": "sfspeech", "clip_id": clip.id, "error": "\(error)", "authorization": status.rawValue])
            }
        }
    case "whisperkit":
        let model = opt("model")!
        do {
            let t0 = Date()
            let pipe = try await WhisperKit(WhisperKitConfig(model: model, verbose: false, logLevel: .none))
            let loadS = Date().timeIntervalSince(t0)
            print("loaded \(model) in \(loadS) s")
            let options = DecodingOptions(language: "en", temperature: 0, withoutTimestamps: true)
            _ = try await pipe.transcribe(audioArray: samples(clips[0]), decodeOptions: options)  // warm
            for clip in clips {
                do {
                    let x = samples(clip)
                    let s = Date()
                    let r = try await withTimeout(60) { try await pipe.transcribe(audioArray: x, decodeOptions: options) }
                    emit(["engine": "whisperkit", "model": model, "clip_id": clip.id, "kind": clip.kind, "ref": clip.text,
                          "hyp": r.map(\.text).joined(separator: " "), "latency_s": Date().timeIntervalSince(s), "load_s": loadS,
                          "feed": "whole clip after the audio ends; warm"])
                } catch {
                    emit(["engine": "whisperkit", "model": model, "clip_id": clip.id, "error": "\(error)"])
                }
            }
        } catch {
            emit(["engine": "whisperkit", "model": model, "error": "\(error)"])
        }
    case "parakeet":
        let versionName = opt("version") ?? "v2"
        let versions: [String: (AsrModelVersion, String)] = [
            "v2": (.v2, "parakeet-tdt-0.6b-v2"), "v3": (.v3, "parakeet-tdt-0.6b-v3"), "ultra": (.ultra, "parakeet-ultra"),
        ]
        guard let (version, model) = versions[versionName] else { print("unknown --version \(versionName)"); break }
        let steps = edgeSteps ? "clip edge padding + quiet clip gain (OpenSuperWhisper v0.15.5)" : "none"
        // OpenSuperWhisper's order: the gain is applied while converting the file, the padding after it.
        func prepared(_ x: [Float]) -> [Float] {
            guard edgeSteps else { return x }
            let lifted = QuietClipGain.lifted(x)
            return ClipEdgePadding.fits(durationSeconds: Double(x.count) / sampleRate) ? ClipEdgePadding.padded(lifted) : lifted
        }
        do {
            let t0 = Date()
            let models = try await AsrModels.downloadAndLoad(version: version)
            let asr = AsrManager(config: .default)
            try await asr.loadModels(models)
            let loadS = Date().timeIntervalSince(t0)
            let layers = await asr.decoderLayerCount
            var warmState = TdtDecoderState.make(decoderLayers: layers)
            _ = try await asr.transcribe(prepared(samples(clips[0])), decoderState: &warmState)  // warm
            for clip in clips {
                do {
                    let raw = samples(clip)
                    let s = Date()
                    let x = prepared(raw)
                    let r = try await withTimeout(60) { var st = TdtDecoderState.make(decoderLayers: layers); return try await asr.transcribe(x, decoderState: &st) }
                    emit(["engine": "parakeet", "model": model, "steps": steps, "clip_id": clip.id, "kind": clip.kind, "ref": clip.text,
                          "hyp": r.text, "latency_s": Date().timeIntervalSince(s), "load_s": loadS, "samples_in": raw.count, "samples_to_model": x.count,
                          "feed": "whole clip after the audio ends; warm"])
                } catch {
                    emit(["engine": "parakeet", "model": model, "steps": steps, "clip_id": clip.id, "error": "\(error)"])
                }
            }
        } catch {
            emit(["engine": "parakeet", "model": model, "steps": steps, "error": "\(error)"])
        }
    case "eos-detector":
        for clip in clips {
            do {
                let x = samples(clip)
                let detector = SpeechDetector(detectionOptions: .init(sensitivityLevel: .medium), reportResults: true)
                let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)  // SpeechDetector runs beside a transcriber
                try await ensureAssets([transcriber])
                let fmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber, detector]) ?? floatFormat
                let analyzer = SpeechAnalyzer(modules: [transcriber, detector])
                try await analyzer.prepareToAnalyze(in: fmt)
                let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
                let start = Date()
                let events = Box<[[String: Any]]>([])
                let reader = Task {
                    for try await r in detector.results {
                        events.v.append(["wall_s": Date().timeIntervalSince(start), "speech": r.speechDetected,
                                         "range_start_s": r.range.start.seconds, "range_end_s": r.range.end.seconds])
                    }
                }
                try await analyzer.start(inputSequence: stream)
                for (offset, b) in chunks(x, format: fmt) {
                    let wait = offset - Date().timeIntervalSince(start)
                    if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
                    cont.yield(AnalyzerInput(buffer: b))
                }
                try await Task.sleep(for: .seconds(max(0, Double(x.count) / sampleRate - Date().timeIntervalSince(start))))
                cont.finish()
                await analyzer.cancelAndFinishNow()
                reader.cancel()
                // An end: a no-speech result whose range starts after speech began, reported while being fed.
                let ends = events.v.filter { ($0["speech"] as! Bool) == false && ($0["range_start_s"] as! Double) > 0.2 }
                let falseEnds = ends.filter { ($0["range_end_s"] as! Double) < clip.end_s - 0.05 }.count
                let firstTrue = ends.first { ($0["range_end_s"] as! Double) >= clip.end_s - 0.05 }
                let detected = firstTrue?["wall_s"] as? Double
                emit(["method": "speechdetector", "param": "sensitivity medium", "clip_id": clip.id, "kind": clip.kind, "end_s": clip.end_s,
                      "detected_s": detected as Any, "delay_s": detected.map { $0 - clip.end_s } as Any, "false_ends": falseEnds,
                      "events": events.v, "feed": "real time, 100 ms chunks", "pad_s": padS])
            } catch {
                emit(["method": "speechdetector", "clip_id": clip.id, "error": "\(error)"])
            }
        }
    case "eos-silero":
        do {
            let vad = try await VadManager()
            // --silence S sets the minimum silence before a speech end (FluidAudio's default is 0.75 s).
            var cfg = VadSegmentationConfig.default
            if let v = opt("silence").flatMap(Double.init) { cfg.minSilenceDuration = v }
            let param = opt("silence") == nil ? "VadSegmentationConfig.default, 256 ms chunks" : "minSilenceDuration \(cfg.minSilenceDuration) s, otherwise default, 256 ms chunks"
            for clip in clips {
                let x = samples(clip)
                var state = await vad.makeStreamState()
                let n = 4096
                var events: [[String: Any]] = []
                var i = 0
                while i < x.count {
                    var chunk = Array(x[i..<min(i + n, x.count)])
                    if chunk.count < n { chunk += [Float](repeating: 0, count: n - chunk.count) }
                    let r = try await vad.processStreamingChunk(chunk, state: state, config: cfg, returnSeconds: true, timeResolution: 2)
                    state = r.state
                    if let e = r.event {
                        events.append(["kind": e.kind == .speechStart ? "start" : "end", "event_time_s": e.time ?? -1,
                                       "detected_s": Double(i + n) / sampleRate])
                    }
                    i += n
                }
                let ends = events.filter { ($0["kind"] as! String) == "end" }
                let falseEnds = ends.filter { ($0["event_time_s"] as! Double) < clip.end_s - 0.05 }.count
                let detected = ends.first { ($0["event_time_s"] as! Double) >= clip.end_s - 0.05 }?["detected_s"] as? Double
                emit(["method": "silero-fluidaudio", "param": param, "clip_id": clip.id, "kind": clip.kind,
                      "end_s": clip.end_s, "detected_s": detected as Any, "delay_s": detected.map { $0 - clip.end_s } as Any,
                      "false_ends": falseEnds, "events": events, "feed": "streaming 4096-sample chunks, timed on the audio clock", "pad_s": padS])
            }
        } catch {
            emit(["method": "silero-fluidaudio", "error": "\(error)"])
        }
    default:
        print("unknown engine \(engine)")
    }
    try? out.close()
}

Task {
    await main()
    exit(0)
}
CFRunLoopRun()
