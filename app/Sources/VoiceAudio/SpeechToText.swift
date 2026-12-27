@preconcurrency import AVFoundation
import FluidAudio
import Foundation
import VoiceCore

/// A speech-to-text engine: one session per turn, fed the sink's frames, finalized when he stops.
public protocol SpeechToText: AnyObject, Sendable {
    /// Loads models (and downloads them the first time).
    func prepare() async throws
    func session(format: AVAudioFormat) async throws -> any STTSession
}

public protocol STTSession: AnyObject, Sendable {
    /// Called from the audio thread.
    func append(_ buffer: AVAudioPCMBuffer)
    func finish() async throws -> String
    func cancel()
}

/// The speech-to-text rows the picker offers: the file's rows whose engine the app runs, which is Parakeet alone.
/// Only Parakeet is kept (Dec 7); Apple's two engines left the app with their rows.
public enum STTCatalog {
    public static let supportedEngines: Set<String> = ["parakeet"]

    public struct Row: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let engine: String
    }

    /// The file's rows the app supports, in the file's order.
    public static func rows(_ file: ModelsFile) -> [Row] {
        file.stt.filter { supportedEngines.contains($0.engine) }.map { Row(id: $0.id, name: $0.name, engine: $0.engine) }
    }

    /// The row the app opens on: his saved pick while it is still a row, else the file's default, else the first row.
    public static func pick(saved: String?, rows: [Row], defaultID: String?) -> String? {
        saved.flatMap { id in rows.first { $0.id == id }?.id }
            ?? rows.first { $0.id == defaultID }?.id ?? rows.first?.id
    }

    /// Every row is Parakeet's, so every row's engine is Parakeet.
    public static func make(_ row: Row) -> any SpeechToText { ParakeetSTT() }
}

public final class Locked<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    public init(_ v: T) { value = v }
    public func with<R>(_ f: (inout T) -> R) -> R { lock.lock(); defer { lock.unlock() }; return f(&value) }
}

// MARK: - Parakeet (FluidAudio)

/// One load, shared: the first caller starts it and every caller, then and later, waits on that same load. A load
/// that failed is forgotten, so the next caller tries again.
/// What this is for: the launch warm-up, the conversation and an early dictation tap must load the 443 MB speech
/// model once between them.
/// Why no library: it is a Task kept under a lock.
/// Frozen by DictationAudioTests.
public final class SharedLoad<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Value, Error>?
    private let load: @Sendable () async throws -> Value

    public init(_ load: @escaping @Sendable () async throws -> Value) { self.load = load }

    public func value() async throws -> Value {
        let t = lock.withLock { () -> Task<Value, Error> in
            if let task { return task }
            let t = Task { [load] in try await load() }
            task = t
            return t
        }
        do {
            return try await t.value
        } catch {
            lock.withLock { if task == t { task = nil } }
            throw error
        }
    }
}

/// Parakeet TDT 0.6B v2 through FluidAudio: the experiments' default, run on the whole take once he stops.
/// The conversation's turns and dictation share the one loaded model and differ only in what they do to the
/// samples before it hears them.
public final class ParakeetSTT: SpeechToText, @unchecked Sendable {
    /// What a take's mono 16 kHz samples go through before the model.
    public typealias Transform = @Sendable ([Float]) -> [Float]

    /// The one loaded model, with one warm pass so the first take is not the slow one.
    public static let shared = SharedLoad<AsrManager> {
        let models = try await AsrModels.downloadAndLoad(version: .v2)
        let m = AsrManager(config: .default)
        try await m.loadModels(models)
        var state = TdtDecoderState.make(decoderLayers: await m.decoderLayerCount)
        _ = try? await m.transcribe([Float](repeating: 0, count: 16000), decoderState: &state)
        return m
    }

    /// A conversation turn: Parakeet wants at least a second of audio, so a short turn is padded with silence.
    public static let conversationTransform: Transform = { samples in
        samples.count < 16000 ? samples + [Float](repeating: 0, count: 16000 - samples.count) : samples
    }

    /// Dictation: OpenSuperWhisper's two edge steps in its order, as the dictation experiment measured them
    /// (sttbench's `prepared`): a take recorded far too quiet is lifted, then 0.3 s of silence goes before it and
    /// 0.8 s after, so a first or last word is not lost. The 1.1 s of padding covers Parakeet's one-second minimum.
    public static let dictationTransform: Transform = { samples in
        let lifted = QuietClipGain.lifted(samples)
        let seconds = Double(samples.count) / Double(ClipEdgePadding.sampleRate)
        return ClipEdgePadding.fits(durationSeconds: seconds) ? ClipEdgePadding.padded(lifted) : lifted
    }

    private let model: SharedLoad<AsrManager>
    private let transform: Transform

    public init(model: SharedLoad<AsrManager> = ParakeetSTT.shared, transform: @escaping Transform = ParakeetSTT.conversationTransform) {
        self.model = model
        self.transform = transform
    }

    /// Dictation's speech to text: always v2 with the edge steps, whatever the conversation's picker has chosen.
    public static func dictation() -> ParakeetSTT { ParakeetSTT(transform: dictationTransform) }

    public func prepare() async throws { _ = try await model.value() }

    public func session(format: AVAudioFormat) async throws -> any STTSession {
        Session(asr: try await model.value(), transform: transform)
    }

    /// The whole take, as the session runs it.
    public func transcribe(_ samples: [Float]) async throws -> String {
        try await Session.transcribe(samples, asr: try await model.value(), transform: transform)
    }

    final class Session: STTSession, @unchecked Sendable {
        let asr: AsrManager
        let transform: Transform
        let buffers = Locked<[AVAudioPCMBuffer]>([])
        init(asr: AsrManager, transform: @escaping Transform) {
            self.asr = asr
            self.transform = transform
        }

        func append(_ buffer: AVAudioPCMBuffer) {
            // The tap reuses its buffer, so keep a copy.
            guard let copy = copyBuffer(buffer) else { return }
            buffers.with { $0.append(copy) }
        }

        func finish() async throws -> String {
            try await Self.transcribe(Convert.mono16k(buffers.with { $0 }), asr: asr, transform: transform)
        }

        static func transcribe(_ samples: [Float], asr: AsrManager, transform: Transform) async throws -> String {
            guard samples.count >= 16000 / 4 else { return "" }  // under 0.25 s: nothing said
            var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
            return try await asr.transcribe(transform(samples), decoderState: &state).text
        }

        func cancel() { buffers.with { $0.removeAll() } }
    }
}

func copyBuffer(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
    guard let c = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: b.frameLength) else { return nil }
    c.frameLength = b.frameLength
    let n = Int(b.frameLength)
    for ch in 0..<Int(b.format.channelCount) {
        if let s = b.floatChannelData?[ch], let d = c.floatChannelData?[ch] { d.update(from: s, count: n) }
        else if let s = b.int16ChannelData?[ch], let d = c.int16ChannelData?[ch] { d.update(from: s, count: n) }
    }
    return c
}

/// Listening over the frame sink: the microphone in the app, file frames in voice-check.
@MainActor
public final class SinkListener: Listening {
    let audio: AudioEngine
    public var stt: any SpeechToText
    /// Starts the frames: the microphone in the app (returns its format), or nothing in voice-check.
    let startFrames: () throws -> AVAudioFormat
    let stopFrames: () -> Void
    private var session: (any STTSession)?

    public init(audio: AudioEngine, stt: any SpeechToText, startFrames: @escaping () throws -> AVAudioFormat, stopFrames: @escaping () -> Void) {
        self.audio = audio
        self.stt = stt
        self.startFrames = startFrames
        self.stopFrames = stopFrames
    }

    public func begin() async throws {
        // Frames that arrive while the engine's session is still starting are held, then handed over,
        // so the first word he says is not lost.
        let hold = Holder()
        audio.sink.setConsumer { hold.push($0) }
        let format = try startFrames()
        let s = try await stt.session(format: format)
        session = s
        hold.attach(s)
    }

    public func end() async throws -> String {
        stopFrames()
        audio.sink.setConsumer(nil)
        guard let s = session else { return "" }
        session = nil
        return try await s.finish()
    }

    public func cancel() {
        stopFrames()
        audio.sink.setConsumer(nil)
        session?.cancel()
        session = nil
    }
}

/// Holds frames until a session is attached, then forwards them in order.
final class Holder: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [AVAudioPCMBuffer] = []
    private var target: (any STTSession)?

    func push(_ b: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        if let target { target.append(b) } else if let c = copyBuffer(b) { pending.append(c) }
    }

    func attach(_ s: any STTSession) {
        lock.lock(); defer { lock.unlock() }
        for b in pending { s.append(b) }
        pending.removeAll()
        target = s
    }
}
