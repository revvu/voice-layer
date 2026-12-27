@preconcurrency import AVFoundation
import Foundation
@testable import VoiceAudio
import VoiceCore

/// The experiments' recorded clips (experiments/audio), with each clip's text and true end from clips.json.
struct Clip: Decodable {
    let id, file, text, kind: String
    let end_s: Double
    let pause_at_s: Double?
    let pause_s: Double?

    static let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../experiments/audio").standardized

    static func all() throws -> [Clip] {
        struct F: Decodable { let clips: [Clip] }
        return try JSONDecoder().decode(F.self, from: Data(contentsOf: dir.appendingPathComponent("clips.json"))).clips
    }

    var url: URL { Self.dir.appendingPathComponent(file) }

    /// 16 kHz mono floats, with `pad` seconds of silence added after the clip's own trailing second.
    func samples(pad: Double = 2) throws -> [Float] {
        let f = try AVAudioFile(forReading: url)
        let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
        try f.read(into: b)
        return Convert.mono16k([b]) + [Float](repeating: 0, count: Int(pad * 16000))
    }
}

/// The app's detector at 16 kHz: Silero and the turn rule with Smart Turn.
func detector() throws -> SileroTurnDetector {
    SileroTurnDetector(sampleRate: 16000, models: try TurnModels.shared())
}

/// Feeds samples to a detector in 100 ms pieces, as the microphone would, and returns its events.
func run(_ d: SileroTurnDetector, _ x: [Float]) -> [SpeechEvent] {
    var out: [SpeechEvent] = []
    var i = 0
    while i < x.count {
        out += d.feed(Array(x[i..<min(i + 1600, x.count)]))
        i += 1600
    }
    return out
}

/// 100 ms buffers of 16 kHz mono floats, as the microphone tap delivers them.
func buffers(_ x: [Float]) -> [AVAudioPCMBuffer] {
    let f = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    return stride(from: 0, to: x.count, by: 1600).map { i in
        let n = min(1600, x.count - i)
        let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(n))!
        b.frameLength = AVAudioFrameCount(n)
        x.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress! + i, count: n) }
        return b
    }
}
