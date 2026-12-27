@preconcurrency import AVFoundation
import FluidAudio
import Foundation

// What this is for: FluidAudio's open voices, offered in the picker beside the Mac's, spoken through the speaker's
// one sentence path (SpeechOut). This file is the one home of which models and voices are in.
// Why custom: FluidAudio has no shared text-to-speech protocol (its TtsBackend is only an enum its command-line tool
// switches on), and each model's manager has its own load and synthesize calls, voice types and sample rate. What is
// left is one adapter per model (text and voice in, samples out) and the fixed list; FluidVoicesTests freezes the
// table, and SpeechOutFluidTests the loader and the speaker's use of it with a fake adapter.

/// One FluidAudio model Voice offers voices of. Lightest first: the picker's order.
/// LFM Audio 2B passed the rule on paper (no gated download, faster than real time on an M5 Pro) and was dropped by
/// the 5-second rule: on the server's M1 Pro, after install, its load plus a one-sentence reply's first sound took
/// about 20 s.
public enum FluidModel: String, CaseIterable, Sendable {
    case paradee, supertonic, chatterboxNano = "chatterbox-nano"

    /// The name a picker row starts with.
    public var name: String {
        switch self {
        case .paradee: return "Paradee"
        case .supertonic: return "Supertonic-3"
        case .chatterboxNano: return "Chatterbox Nano"
        }
    }

    /// The model's samples per second, as its manager documents it.
    public var sampleRate: Double { self == .supertonic ? 44_100 : 24_000 }

    /// The real adapter, which downloads through FluidAudio's own calls into its text-to-speech cache,
    /// ~/.cache/fluidaudio/Models.
    public func adapter() -> any FluidAdapter {
        switch self {
        case .paradee: return ParadeeAdapter()
        case .supertonic: return SupertonicAdapter()
        case .chatterboxNano: return ChatterboxNanoAdapter()
        }
    }
}

/// One voice on the list: its id (never a Mac identifier: those read com.apple.…), its model, the model's own name
/// for it, and what the picker shows.
public struct FluidVoice: Hashable, Sendable {
    public static let prefix = "fluidaudio."
    public let model: FluidModel
    /// The model's own name for the voice (for Chatterbox Nano, which has one built-in voice, "default").
    public let voice: String
    /// The name the preview says: "Hi, I'm Heart."
    public let name: String
    /// What the row adds after the name.
    public let detail: String

    public var id: String { "\(Self.prefix)\(model.rawValue).\(voice)" }
    /// The row's label, in the shape of the Mac rows' "Ava (Premium)".
    public var label: String { "\(model.name) · \(name) (\(detail))" }

    /// The fixed list, lightest model first: the open voices kept (Dec 7), two of Paradee's, three of
    /// Supertonic-3's and Chatterbox Nano's one.
    public static let all: [FluidVoice] = [
        .init(model: .paradee, voice: "af_heart", name: "Heart", detail: "American, female"),
        .init(model: .paradee, voice: "am_puck", name: "Puck", detail: "American, male"),
        .init(model: .supertonic, voice: "F1", name: "Female 1", detail: "female"),
        .init(model: .supertonic, voice: "M1", name: "Male 1", detail: "male"),
        .init(model: .supertonic, voice: "M3", name: "Male 3", detail: "male"),
        .init(model: .chatterboxNano, voice: "default", name: "Chatterbox", detail: "its one voice"),
    ]

    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    /// The voice with this id, if it is on the list.
    public static func voice(_ id: String) -> FluidVoice? { byID[id] }

    /// The voices of one model, in the list's order.
    public static func voices(of model: FluidModel) -> [FluidVoice] { all.filter { $0.model == model } }
}

/// One model behind FluidAudio's own calls: load (downloading if missing) and turn a sentence into samples at the
/// model's rate. An adapter is used by one task at a time: FluidModels serialises every call to it.
public protocol FluidAdapter: AnyObject, Sendable {
    func load() async throws
    func synthesize(_ text: String, voice: String) async throws -> [Float]
    func unload() async
}

// MARK: - The adapters, one per model

/// Paradee v1.3 int8 (FluidInference/paradee-8m-coreml), 24 kHz.
final actor ParadeeAdapter: FluidAdapter {
    private var manager: ParadeeManager?

    func load() async throws {
        let m = ParadeeManager(version: .v13, variant: .int8)
        let voices = Set(FluidVoice.voices(of: .paradee).compactMap { ParadeeVoice(rawValue: $0.voice) })
        try await m.initialize(voices: voices)
        manager = m
    }

    func synthesize(_ text: String, voice: String) async throws -> [Float] {
        guard let manager, let v = ParadeeVoice(rawValue: voice) else { throw FluidVoiceError.notLoaded(voice) }
        return try await manager.synthesize(text: text, voice: v)
    }

    func unload() async {
        await manager?.cleanup()
        manager = nil
    }
}

/// Supertonic-3 with the ANE-bucketed int4 vector estimator (FluidInference/supertonic-3-coreml), 44.1 kHz; each
/// voice's style comes through FluidAudio's own downloader.
final actor SupertonicAdapter: FluidAdapter {
    private var manager: Supertonic3Manager?
    private var styles: [String: Supertonic3VoiceStyle] = [:]

    func load() async throws {
        let m = Supertonic3Manager(vectorEstimator: .aneBucketed(.int4))
        try await m.initialize()
        for v in FluidVoice.voices(of: .supertonic) {
            guard let typed = Supertonic3Voice(name: v.voice) else { throw FluidVoiceError.notLoaded(v.voice) }
            styles[v.voice] = try await Supertonic3ResourceDownloader.loadVoiceStyle(typed)
        }
        manager = m
    }

    func synthesize(_ text: String, voice: String) async throws -> [Float] {
        guard let manager, let style = styles[voice] else { throw FluidVoiceError.notLoaded(voice) }
        return try await manager.synthesize(text: text, language: "en", style: style).samples
    }

    func unload() async {
        await manager?.cleanup()
        manager = nil
        styles = [:]
    }
}

/// Chatterbox Nano's one built-in voice (FluidInference/chatterbox-nano-coreml), 24 kHz.
final actor ChatterboxNanoAdapter: FluidAdapter {
    private var manager: ChatterboxNanoManager?

    func load() async throws {
        let m = ChatterboxNanoManager()
        try await m.initialize()
        manager = m
    }

    func synthesize(_ text: String, voice: String) async throws -> [Float] {
        guard let manager else { throw FluidVoiceError.notLoaded(voice) }
        return try await manager.synthesize(text: text).samples
    }

    func unload() async { manager = nil }
}

public enum FluidVoiceError: Error, CustomStringConvertible {
    case notLoaded(String)
    case unknownVoice(String)

    public var description: String {
        switch self {
        case .notLoaded(let v): return "the model of voice \(v) is not loaded"
        case .unknownVoice(let id): return "\(id) is not on the list of FluidAudio voices"
        }
    }
}

// MARK: - Loading and residency

/// Which models are loaded, and the one prepare step: download if missing, load, and speak one line per listed
/// voice, discarding the sound, so each voice's own first-use work (a voice pack, a prefill) is done too. The first
/// prepare on a Mac compiles the model for the Neural Engine into the running app's cache (tens of seconds); later
/// ones only load it (about a second). `Voice --prepare-voices` runs it for every model at install; the speaker runs
/// it when a place's voice needs a model. A model stays loaded while some place holds one of its voices.
@MainActor
public final class FluidModels {
    public static let warmLine = "Ready."
    private let adapters: [FluidModel: any FluidAdapter]
    private var loaded: Set<FluidModel> = []
    private var loading: [FluidModel: Task<Void, Error>] = [:]
    /// One line per model loaded, with its seconds.
    public var log: (String) -> Void = { NSLog("%@", $0) }

    nonisolated public init(adapters: [FluidModel: any FluidAdapter] = Dictionary(uniqueKeysWithValues:
        FluidModel.allCases.map { ($0, $0.adapter()) })) {
        self.adapters = adapters
    }

    public func isLoaded(_ model: FluidModel) -> Bool { loaded.contains(model) }

    /// Prepares the model, once: callers while it loads wait on the same load. Returns its seconds (0 if it was
    /// already loaded).
    @discardableResult
    public func prepare(_ model: FluidModel) async throws -> Double {
        if loaded.contains(model) { return 0 }
        let t0 = Date()
        if let running = loading[model] {
            try await running.value
            return Date().timeIntervalSince(t0)
        }
        guard let adapter = adapters[model] else { throw FluidVoiceError.unknownVoice(model.rawValue) }
        let loadSeconds = Locked(0.0)
        let task = Task<Void, Error> {
            let l0 = Date()
            try await adapter.load()
            loadSeconds.with { $0 = Date().timeIntervalSince(l0) }
            for v in FluidVoice.voices(of: model) { _ = try await adapter.synthesize(Self.warmLine, voice: v.voice) }
        }
        loading[model] = task
        defer { loading[model] = nil }
        do {
            try await task.value
        } catch {
            log("Voice: FluidAudio model \(model.rawValue) failed to load: \(error)")
            throw error
        }
        loaded.insert(model)
        let seconds = Date().timeIntervalSince(t0)
        log("Voice: FluidAudio model \(model.rawValue) loaded in \(String(format: "%.2f", seconds)) s "
            + "(load \(String(format: "%.2f", loadSeconds.with { $0 })) s, one warm line per voice after it)")
        return seconds
    }

    /// Starts the model's prepare without waiting for it.
    public func prepareInBackground(_ model: FluidModel) {
        guard !loaded.contains(model), loading[model] == nil else { return }
        Task { try? await self.prepare(model) }
    }

    /// Lets go of every loaded model none of these voice ids belongs to.
    public func keep(voices ids: Set<String>) {
        let held = Set(ids.compactMap { FluidVoice.voice($0)?.model })
        for model in loaded.subtracting(held) {
            loaded.remove(model)
            guard let adapter = adapters[model] else { continue }
            log("Voice: FluidAudio model \(model.rawValue) let go: no place holds its voices")
            Task { await adapter.unload() }
        }
    }

    /// The sentence's samples in the voice, as a buffer at the model's rate; the model must be loaded.
    public func synthesize(_ text: String, voice: FluidVoice) async throws -> AVAudioPCMBuffer {
        guard loaded.contains(voice.model), let adapter = adapters[voice.model] else {
            throw FluidVoiceError.notLoaded(voice.id)
        }
        let samples = try await adapter.synthesize(text, voice: voice.voice)
        return Self.buffer(samples, rate: voice.model.sampleRate)
    }

    /// Mono float samples as one buffer.
    nonisolated static func buffer(_ samples: [Float], rate: Double) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(samples.count, 1)))!
        buf.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            if let base = src.baseAddress { buf.floatChannelData![0].update(from: base, count: samples.count) }
        }
        return buf
    }
}
