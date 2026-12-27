@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import VoiceAudio
import VoiceCore

/// Collects what a turn's capture hands to speech to text.
final class Collector: STTSession, @unchecked Sendable {
    let buffers = Locked<[AVAudioPCMBuffer]>([])
    func append(_ b: AVAudioPCMBuffer) { buffers.with { $0.append(b) } }
    func finish() async throws -> String { "" }
    func cancel() {}
}

func firstWord(_ s: String) -> String {
    s.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).first.map(String.init) ?? ""
}

@Suite(.serialized) struct HandsFreeTests {
    /// Runs one clip through the input tap as the app does: capture from the detected start, to the clip's end (where
    /// the turn ends is Smart Turn's call, and EndOfSpeechTests' question).
    func capture(_ c: Clip, preRoll: Double) throws -> [AVAudioPCMBuffer] {
        let tap = InputTap(preRoll: preRoll)
        let collector = Collector()
        var holder: Holder?
        tap.onEvent = { e in
            if e.kind == .started, holder == nil { holder = tap.beginCapture(); holder?.attach(collector) }
        }
        for b in buffers(try c.samples()) { tap.push(b); tap.waitForDetector() }
        tap.endCapture()
        #expect(holder != nil, "\(c.id) started no turn")
        return collector.buffers.with { $0 }
    }

    func transcribe(_ bs: [AVAudioPCMBuffer], _ stt: ParakeetSTT) async throws -> String {
        let s = try await stt.session(format: bs[0].format)
        for b in bs { s.append(b) }
        return try await s.finish()
    }

    /// A turn's transcript starts with its clip's first word: the half-second pre-roll gives speech to text the
    /// audio from where the speech began. Without it, speech to text starts where the detector noticed the speech.
    @Test func aTurnsTranscriptKeepsItsFirstWord() async throws {
        let stt = ParakeetSTT()
        try await stt.prepare()
        let clips = try Clip.all().filter { $0.kind == "turn" && $0.id.hasSuffix("heart") }.prefix(8)
        #expect(clips.count == 8)
        var lostWithout = 0
        for c in clips {
            let with = try await transcribe(try capture(c, preRoll: 0.5), stt)
            #expect(firstWord(with) == firstWord(c.text), "\(c.id): \"\(with)\" for \"\(c.text)\"")
            let without = try await transcribe(try capture(c, preRoll: 0), stt)
            if firstWord(without) != firstWord(c.text) { lostWithout += 1 }
            print("pre-roll \(c.id): with \"\(with)\" | without \"\(without)\"")
        }
        #expect(lostWithout >= clips.count / 2, "no clip lost its first word without the pre-roll, so this test would not catch a broken one")
    }
}

/// The pre-roll ring keeps the last half second and hands over what follows a sample.
@Suite struct PreRollTests {
    @Test func keepsTheLastHalfSecond() {
        var r = PreRoll(seconds: 0.5)
        let bs = buffers([Float](repeating: 0, count: 32000))  // 20 buffers of 100 ms
        for (i, b) in bs.enumerated() { r.append(b, start: i * 1600) }
        let held = r.buffers.reduce(0) { $0 + Int($1.buffer.frameLength) }
        #expect(held >= 8000 && held < 8000 + 1600)
        #expect(r.buffers.first?.start == 32000 - 8000)
        #expect(r.from(30000).count == 2)  // the buffers holding samples 30000 to 31999
        #expect(r.from(28800).count == 2)
        #expect(r.from(28799).count == 3)
    }
}
