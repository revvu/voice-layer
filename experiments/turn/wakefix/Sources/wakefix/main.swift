// What this is for: the wake-fix bench (experiments/turn/README.md, "Wake fixes") asks whether a recogniser that is
// given the open apps' names writes them down. It transcribes whole clips with one engine and prints one JSON line per
// clip (its words, its time, and any terms the vocabulary spotter detected) to stdout, which wakefix.py turns into
// numbers-only lines. Engines:
//   parakeet           Parakeet TDT 0.6B v2 through FluidAudio's AsrManager, as the app's ParakeetSTT runs it
//   parakeet-vocab     the same transcript, rescored by FluidAudio's VocabularyBoostingSession (CTC keyword spotter
//                      over a separate Parakeet CTC 110M encoder) with the names as its vocabulary
//   apple              SpeechAnalyzer with a SpeechTranscriber, as the app's AppleSpeechSTT configures it
//   apple-context      the same, with the names as AnalysisContext contextual strings (tag .general)
//   dictation-context  SpeechAnalyzer with a DictationTranscriber (Apple's docs tie contextual strings to it), names given
// Why custom: it is glue over each engine's own documented API (FluidAudio's CustomVocabulary.md usage example, Apple's
// AnalysisContext); no library runs these engines side by side on one person's clips.
// Usage: wakefix <engine> <name,name> <16 kHz mono wav>...
import AVFoundation
import FluidAudio
import Foundation
import Speech

func samples(_ url: URL) throws -> [Float] {
    let f = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
    guard f.processingFormat.sampleRate == 16000, f.processingFormat.channelCount == 1 else {
        throw NSError(domain: "wakefix", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(url.lastPathComponent) is not 16 kHz mono"])
    }
    let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
    try f.read(into: b)
    return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
}

func emit(_ d: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])
    print(String(data: data, encoding: .utf8)!)
    fflush(stdout)
}

func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

let args = CommandLine.arguments
guard args.count >= 4 else {
    FileHandle.standardError.write("usage: wakefix <engine> <name,name> <wav>...\n".data(using: .utf8)!)
    exit(2)
}
let engine = args[1]
let names = args[2].split(separator: ",").map(String.init)
let files = args[3...].map { URL(fileURLWithPath: $0) }
let locale = Locale(identifier: "en-US")

func appleTranscribe(_ url: URL, dictation: Bool, context: Bool) async throws -> String {
    let module: any SpeechModule
    let results: AsyncThrowingStream<String, Error>
    if dictation {
        let t = DictationTranscriber(locale: locale, preset: .shortDictation)
        module = t
        results = AsyncThrowingStream { c in Task { do { for try await r in t.results where r.isFinal { c.yield(String(r.text.characters)) }; c.finish() } catch { c.finish(throwing: error) } } }
    } else {
        let t = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
        module = t
        results = AsyncThrowingStream { c in Task { do { for try await r in t.results where r.isFinal { c.yield(String(r.text.characters)) }; c.finish() } catch { c.finish(throwing: error) } } }
    }
    if let req = try await AssetInventory.assetInstallationRequest(supporting: [module]) { try await req.downloadAndInstall() }
    let analyzer = SpeechAnalyzer(modules: [module])
    if context {
        let ctx = AnalysisContext()
        ctx.contextualStrings[.general] = names
        try await analyzer.setContext(ctx)
    }
    let file = try AVAudioFile(forReading: url)
    let reader = Task { () -> String in var s = ""; for try await x in results { s += x }; return s }
    if let end = try await analyzer.analyzeSequence(from: file) {
        try await analyzer.finalizeAndFinish(through: end)
    } else {
        await analyzer.cancelAndFinishNow()
    }
    return try await reader.value
}

do {
    switch engine {
    case "parakeet", "parakeet-vocab":
        let asr = AsrManager(config: .default)
        try await asr.loadModels(try await AsrModels.downloadAndLoad(version: .v2))
        var session: VocabularyBoostingSession?
        if engine == "parakeet-vocab" {
            let ctc = try await CtcModels.downloadAndLoad(variant: .ctc110m)
            let vocab = CustomVocabularyContext(terms: names.map { CustomVocabularyTerm(text: $0) })
            session = try await VocabularyBoostingSession(vocabulary: vocab, ctcModels: ctc)
            FileHandle.standardError.write("ctc models at \(ctc.directory?.path ?? CtcModels.defaultCacheDirectory(for: .ctc110m).path)\n".data(using: .utf8)!)
        }
        var warm = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
        _ = try? await asr.transcribe([Float](repeating: 0, count: 16000), decoderState: &warm)
        for url in files {
            let x = try samples(url)
            let padded = x.count < 16000 ? x + [Float](repeating: 0, count: 16000 - x.count) : x
            let t0 = now()
            var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
            let r = try await asr.transcribe(padded, decoderState: &state)
            let t1 = now()
            var text = r.text
            var detected: [String] = []
            var rescoreS = 0.0
            if let session {
                let out = await session.rescore(text: r.text, tokenTimings: r.tokenTimings ?? [], audioSamples: padded)
                rescoreS = now() - t1
                text = out?.text ?? r.text
                detected = out?.detectedTerms ?? []
            }
            emit(["file": url.path, "engine": engine, "text": text, "detected": detected, "asr_s": t1 - t0,
                  "rescore_s": rescoreS, "audio_s": Double(x.count) / 16000])
        }
    case "apple", "apple-context", "dictation-context":
        for url in files {
            let x = try samples(url)
            let t0 = now()
            let text = try await appleTranscribe(url, dictation: engine == "dictation-context", context: engine != "apple")
            emit(["file": url.path, "engine": engine, "text": text, "detected": [String](), "asr_s": now() - t0,
                  "rescore_s": 0.0, "audio_s": Double(x.count) / 16000])
        }
    default:
        FileHandle.standardError.write("unknown engine \(engine)\n".data(using: .utf8)!)
        exit(2)
    }
} catch {
    emit(["engine": engine, "error": "\(error)"])
    exit(1)
}
