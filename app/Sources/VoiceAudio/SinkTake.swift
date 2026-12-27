@preconcurrency import AVFoundation
import FluidAudio
import Foundation
import VoiceCore
import VoiceLink

/// An attached app's take over the frame sink: the microphone in Voice, file frames in voice-check. Its samples go to
/// Attach as they arrive (the level lines, end of speech and a live take's words), and the whole take to Parakeet once
/// it ends, unless the take was live.
@MainActor
public final class SinkTake: ListenTaking {
    let audio: AudioEngine
    let asr: SharedLoad<AsrManager>
    let startFrames: () throws -> AVAudioFormat
    let stopFrames: () -> Void
    /// What `begin` waits on before the microphone starts: its permission in Voice.
    let mayListen: () async -> Bool
    private let samples = Locked<[Float]>([])
    private let conversion = Locked(TakeConversion())

    public let model = "parakeet-tdt-0.6b-v2"

    public init(audio: AudioEngine, asr: SharedLoad<AsrManager> = ParakeetSTT.shared, mayListen: @escaping () async -> Bool = { true },
                startFrames: @escaping () throws -> AVAudioFormat, stopFrames: @escaping () -> Void) {
        self.audio = audio
        self.asr = asr
        self.mayListen = mayListen
        self.startFrames = startFrames
        self.stopFrames = stopFrames
    }

    public func begin(onAudio: @escaping @MainActor ([Float]) -> Void) async throws {
        guard await mayListen() else { throw LinkError("Voice may not use the microphone: allow it in System Settings, Privacy & Security, Microphone") }
        samples.with { $0.removeAll() }
        conversion.with { $0 = TakeConversion() }
        audio.sink.setConsumer { [samples, conversion] buffer in
            let out = conversion.with { $0.feed(buffer) }
            guard !out.isEmpty else { return }
            samples.with { $0.append(contentsOf: out) }
            // The main queue keeps the buffers' order, which a Task per buffer would not.
            DispatchQueue.main.async { MainActor.assumeIsolated { onAudio(out) } }
        }
        do { _ = try startFrames() } catch {
            audio.sink.setConsumer(nil)
            throw error
        }
    }

    public func end() async throws -> ListenTranscript {
        try await Self.transcribe(try endRecording(), asr: try await asr.value())
    }

    public func endRecording() throws -> [Float] {
        stopFrames()
        audio.sink.setConsumer(nil)
        let (tail, lost) = conversion.with { c in (c.flush(), c.lost) }
        let all = samples.with { s -> [Float] in
            s.append(contentsOf: tail)
            defer { s.removeAll() }
            return s
        }
        guard !lost else { throw LinkError("the microphone's audio could not be converted to 16 kHz") }
        return all
    }

    public func cancel() {
        stopFrames()
        audio.sink.setConsumer(nil)
        conversion.with { $0 = TakeConversion() }
        samples.with { $0.removeAll() }
    }

    /// The take, lifted when recorded far too quiet as dictation's is, with 0.8 s of silence after it so its last word
    /// is kept and Parakeet has its one second. Nothing goes before it, so the words' times are the take's own.
    /// Under 0.25 s nothing was said, as for a conversation turn.
    static func transcribe(_ samples: [Float], asr: AsrManager) async throws -> ListenTranscript {
        guard samples.count >= Int(TakeMeter.sampleRate) / 4 else { return ListenTranscript(text: "", words: []) }
        let padded = QuietClipGain.lifted(samples) + [Float](repeating: 0, count: Int(ClipEdgePadding.trailingSeconds * TakeMeter.sampleRate))
        var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
        let result = try await asr.transcribe(padded, decoderState: &state)
        let words = buildWordTimings(from: result.tokenTimings ?? []).map {
            VoiceLink.Word(w: $0.word, start: $0.startTime, end: $0.endTime)
        }
        return ListenTranscript(text: result.text.trimmingCharacters(in: .whitespacesAndNewlines), words: words)
    }
}

/// A take's microphone buffers as 16 kHz mono. One converter serves while the input's format holds, so the resampler
/// sees one continuous signal; a device change restarts the input in another format, and then the old converter is
/// flushed and a new one made from the new format.
struct TakeConversion {
    static let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: TakeMeter.sampleRate, channels: 1, interleaved: false)!
    private var stream: Convert.Stream?
    /// A buffer could not be converted: the take's words would be missing some of what was said.
    private(set) var lost = false

    mutating func feed(_ buffer: AVAudioPCMBuffer) -> [Float] {
        var out: [Float] = []
        if let old = stream, old.source != buffer.format { out = flush() }
        if stream == nil { stream = Convert.Stream(from: buffer.format, to: Self.target) }
        guard let converted = stream?.convert(buffer) else {
            lost = true
            return out
        }
        return out + Self.floats(converted)
    }

    /// What the converter still holds; the next buffer starts a new one.
    mutating func flush() -> [Float] {
        defer { stream = nil }
        guard let stream else { return [] }
        guard let tail = stream.convert(nil) else {
            lost = true
            return []
        }
        return Self.floats(tail)
    }

    static func floats(_ buffer: AVAudioPCMBuffer?) -> [Float] {
        guard let buffer, let ch = buffer.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: ch, count: Int(buffer.frameLength)))
    }
}
