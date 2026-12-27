@preconcurrency import AVFoundation
import FluidAudio
import Foundation
import VoiceCore

/// A live take's speech to text (`voice listen --live`), ported from 3D Scratch's scratch-ear: NVIDIA's Parakeet
/// Unified 0.6B streaming model through FluidAudio at the 640 ms tier, and, when the listen passes words to boost,
/// FluidAudio's CTC vocabulary rescoring over the whole take once it ends. Audio stays in memory.
///
/// The 640 ms tier is [70, 7, 1] encoder frames of 80 ms: each step decodes 0.56 s of new audio with 0.08 s of
/// look-ahead. FluidAudio's 150-file LibriSpeech sweep put it at 2.40% word error against 2.37% for 320 ms, at 27x
/// real time against 10x. experiments/live measures it on say clips.
public final class LiveSpeech: LiveTranscribing, @unchecked Sendable {
    public static let tier = UnifiedConfig(leftFrames: 70, chunkFrames: 7, rightFrames: 1)
    public let model = "parakeet-unified-640ms"
    static let sampleRate = 16_000.0
    static var secondsPerFrame: Double { Double(tier.frameSamples) / Double(tier.sampleRate) }

    /// The streaming model, loaded once (about 0.6 GB, downloaded into FluidAudio's cache the first time).
    let manager = SharedLoad<StreamingUnifiedAsrManager> {
        let m = StreamingUnifiedAsrManager(config: LiveSpeech.tier)
        try await m.loadModels()
        return m
    }
    /// Parakeet CTC 110M, the keyword spotter vocabulary boosting uses, loaded at the first listen that boosts.
    let ctc = SharedLoad<CtcModels> { try await CtcModels.downloadAndLoad(variant: .ctc110m) }
    private let frontier = Frontier()
    /// The take's state, touched by one caller at a time: Attach feeds a take in order and finishes it after the last
    /// feed returned.
    private let state = Locked(TakeState())

    struct TakeState {
        var tokens: [TokenTiming] = []
        /// The take's audio at 16 kHz, held for the rescore at its end; dropped once it ends.
        var audio: [Float] = []
        var boosting: VocabularyBoostingSession?
    }

    public init() {}

    public func prepare(boost: [String]) async throws {
        let m = try await manager.value()
        let frontier = self.frontier
        await m.setEncoderOutputCallback { _, localFrames, globalOrigin in
            frontier.set(globalOrigin + localFrames.upperBound)
        }
        if !boost.isEmpty { _ = try await ctc.value() }
    }

    public func begin(boost: [String]) async throws {
        let m = try await manager.value()
        try await m.reset()
        frontier.reset()
        var boosting: VocabularyBoostingSession?
        if !boost.isEmpty {
            // Terms of one letter are kept: FluidAudio skips terms under 3 characters by default, and a letter is how
            // an app such as 3D Scratch names a point.
            let vocabulary = CustomVocabularyContext(terms: boost.map { CustomVocabularyTerm(text: $0) }, minTermLength: 1)
            boosting = try await VocabularyBoostingSession(
                vocabulary: vocabulary, ctcModels: try await ctc.value(), config: VocabularyBoostingSession.itnDefaultConfig)
        }
        state.with { $0 = TakeState(boosting: boosting) }
    }

    public func feed(_ samples: [Float]) async throws -> LiveHeard {
        let m = try await manager.value()
        state.with { $0.audio.append(contentsOf: samples) }
        try await m.appendAudio(Self.buffer(samples))
        try await m.processBufferedAudio()
        return await collect(m)
    }

    public func finish() async throws -> (heard: LiveHeard, rescored: String?) {
        let m = try await manager.value()
        _ = try await m.finish()
        let heard = await collect(m)
        let (tokens, audio, boosting) = state.with { s in
            defer { s = TakeState() }
            return (s.tokens, s.audio, s.boosting)
        }
        guard let boosting, !tokens.isEmpty,
              let rescored = await boosting.rescore(text: tokens.map(\.token).joined(), tokenTimings: tokens, audioSamples: audio),
              rescored.wasModified
        else { return (heard, nil) }
        return (heard, rescored.text)
    }

    public func cancel() async {
        state.with { $0 = TakeState() }
        try? await manager.value().reset()
        frontier.reset()
    }

    private func collect(_ m: StreamingUnifiedAsrManager) async -> LiveHeard {
        let timings = await m.consumeTokenTimings()
        state.with { $0.tokens.append(contentsOf: timings) }
        return LiveHeard(pieces: timings.map { LivePiece(text: $0.token, start: $0.startTime, end: $0.endTime) },
                         decodedUntil: Double(frontier.value) * Self.secondsPerFrame)
    }

    static func buffer(_ samples: [Float]) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(samples.count, 1)))!
        b.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            if let base = src.baseAddress { b.floatChannelData![0].update(from: base, count: samples.count) }
        }
        return b
    }

    /// The decoder's read position in encoder frames, set from the encoder callback on the manager's actor.
    final class Frontier: @unchecked Sendable {
        private let lock = NSLock()
        private var frames = 0
        func set(_ value: Int) { lock.withLock { frames = max(frames, value) } }
        func reset() { lock.withLock { frames = 0 } }
        var value: Int { lock.withLock { frames } }
    }
}
