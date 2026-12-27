@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import VoiceAudio

/// A voice's buffers, converted one after another into the player's format, give the same signal as converting
/// the whole utterance at once: no seam between buffers.
@Suite struct ConvertStreamTests {
    static func tone(rate: Double, seconds: Double) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
        let n = Int(rate * seconds)
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
        b.frameLength = AVAudioFrameCount(n)
        for i in 0..<n { b.floatChannelData![0][i] = Float(sin(2 * Double.pi * 440 * Double(i) / rate)) * 0.5 }
        return b
    }

    static func samples(_ b: AVAudioPCMBuffer) -> [Float] {
        Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
    }

    /// The buffer cut into pieces of `size` frames, as the synthesizer hands them over.
    static func pieces(_ b: AVAudioPCMBuffer, size: Int) -> [AVAudioPCMBuffer] {
        stride(from: 0, to: Int(b.frameLength), by: size).map { at in
            let n = min(size, Int(b.frameLength) - at)
            let p = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: AVAudioFrameCount(n))!
            p.frameLength = AVAudioFrameCount(n)
            p.floatChannelData![0].update(from: b.floatChannelData![0] + at, count: n)
            return p
        }
    }

    @Test(arguments: [(16000.0, 232), (22050.0, 10), (22050.0, 4096)])
    func buffersConvertedInTurnMatchTheWholeSignalConvertedOnce(_ rate: Double, _ size: Int) throws {
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false)!
        let whole = Self.tone(rate: rate, seconds: 1)
        let once = Self.samples(try #require(Convert.buffer(whole, to: target)))
        let stream = try #require(Convert.Stream(from: whole.format, to: target))
        var streamed: [Float] = []
        for p in Self.pieces(whole, size: size) { streamed += Self.samples(try #require(stream.convert(p))) }
        streamed += Self.samples(try #require(stream.convert(nil)))
        #expect(streamed.count == once.count)
        let worst = zip(streamed, once).map { abs($0 - $1) }.max() ?? 1
        #expect(worst < 1e-4)
        // Nothing lost: a second of sound in, a second out.
        #expect(abs(streamed.count - 48000) < 64)
    }

    @Test func theSameFormatPassesThroughUntouched() throws {
        let whole = Self.tone(rate: 48000, seconds: 0.1)
        let stream = try #require(Convert.Stream(from: whole.format, to: whole.format))
        #expect(stream.convert(whole) === whole)
        #expect(stream.convert(nil)?.frameLength == 0)
    }
}
