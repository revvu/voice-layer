@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import VoiceAudio
import VoiceCore

/// Level 3's trigger and pre-roll on the experiments' rendered clips.
@Suite(.serialized) struct InterruptTests {
    /// The first `seconds` of a clip's speech, with silence before and after: a fragment of talk.
    func fragment(_ c: Clip, seconds: Double) throws -> [Float] {
        let x = try c.samples(pad: 0)
        let start = firstLoud(x)
        let n = Int(seconds * 16000)
        let silence = [Float](repeating: 0, count: 8000)
        return silence + Array(x[start..<min(start + n, x.count)]) + silence + silence + silence
    }

    func firstLoud(_ x: [Float]) -> Int {
        var i = 0
        while i + 160 <= x.count {
            var sum: Float = 0
            for v in x[i..<(i + 160)] { sum += v * v }
            if 20 * log10(max((sum / 160).squareRoot(), 1e-7)) > -45 { return i }  // the first 10 ms louder than -45 dBFS
            i += 160
        }
        return 0
    }

    func triggers(_ x: [Float]) -> Bool {
        run(try! detector(), x).contains { $0.kind == .started }
    }

    /// The trigger is level 2's start of speech, max(0.25 s, its 0.3 s minimum): fragments of 0.1 to 0.25 s of
    /// speech never interrupt (a cough, a "hm", a word of its own voice left over), and 0.5 s always does.
    /// The shortest fragment that triggers, per clip, is printed as the tuning record.
    @Test func shortFragmentsDoNotInterruptAndHalfASecondDoes() throws {
        #expect(EndOfSpeech.minSpeech >= 0.25)
        let clips = try Clip.all().filter { $0.kind == "turn" }
        #expect(clips.count >= 20)
        for c in clips {
            for s in [0.1, 0.15, 0.2, 0.25] {
                #expect(!triggers(try fragment(c, seconds: s)), "\(c.id): \(s) s of speech interrupted")
            }
            #expect(triggers(try fragment(c, seconds: 0.5)), "\(c.id): 0.5 s of speech did not interrupt")
            let shortest = stride(from: 0.25, through: 0.5, by: 0.01).first { (try? triggers(fragment(c, seconds: $0))) == true }
            print("trigger \(c.id): shortest fragment that interrupts \(shortest.map { String(format: "%.2f", $0) } ?? "none") s")
        }
    }

    /// What speech to text hears of a clip when the capture begins `late` seconds after the detector decided, to the
    /// clip's end (where the turn ends is Smart Turn's call, and EndOfSpeechTests' question).
    func transcribeInterruption(_ c: Clip, preRoll: Double, late: Double, _ stt: ParakeetSTT) async throws -> String {
        let tap = InputTap(preRoll: preRoll)
        let collector = Collector()
        var decided: Int?
        var holder: Holder?
        tap.onEvent = { e in
            if e.kind == .started, decided == nil { decided = Int(e.decided * 16000) }
        }
        var pushed = 0
        for b in buffers(try c.samples()) {
            tap.push(b)
            tap.waitForDetector()
            pushed += Int(b.frameLength)
            if let d = decided, holder == nil, pushed >= d + Int(late * 16000) {
                holder = tap.beginCapture()
                holder?.attach(collector)
            }
        }
        tap.endCapture()
        let bs = collector.buffers.with { $0 }
        let s = try await stt.session(format: bs[0].format)
        for b in bs { s.append(b) }
        return try await s.finish()
    }

    /// An interruption's capture starts later than a level 2 turn's: the reply is stopped first. With the one-second
    /// pre-roll, the transcript still starts with the clip's first word when the capture begins 0.3 s after the
    /// detector decided; level 2's half second loses it.
    @Test func anInterruptionsTranscriptKeepsItsFirstWord() async throws {
        let stt = ParakeetSTT()
        try await stt.prepare()
        let clips = try Clip.all().filter { $0.kind == "turn" && $0.id.hasSuffix("heart") }.prefix(8)
        #expect(clips.count == 8)
        var lostWithHalf = 0
        for c in clips {
            let text = try await transcribeInterruption(c, preRoll: InputTap.defaultPreRoll, late: 0.3, stt)
            #expect(firstWord(text) == firstWord(c.text), "\(c.id): \"\(text)\" for \"\(c.text)\"")
            let half = try await transcribeInterruption(c, preRoll: 0.5, late: 0.3, stt)
            if firstWord(half) != firstWord(c.text) { lostWithHalf += 1 }
            print("interrupt pre-roll \(c.id): 1 s \"\(text)\" | 0.5 s \"\(half)\"")
        }
        #expect(lostWithHalf >= clips.count / 2, "the half-second pre-roll kept the first words, so this test would not catch it")
    }
}
