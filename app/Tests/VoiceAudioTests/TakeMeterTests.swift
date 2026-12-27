import Foundation
import Testing
import VoiceCore

/// An app's take's end of speech and level (TakeMeter): Voice Layer's measured energy rule, 0.7 s of quiet below
/// -45 dBFS after speech (experiments/RESULTS.md, energy-timer: 0.70 s after the true end on average, at most 0.73 s,
/// no false end on the paused clips), sent as the end_of_speech line scratch-ear's apps read.
struct TakeMeterTests {
    /// Each recorded clip, fed as the sink hands buffers over (100 ms), with 2 s of quiet after: one end of speech,
    /// 0.6 to 0.8 s after the clip's true end, including the clips that pause mid-sentence.
    @Test func eachClipEndsOnceJustAfterItsTrueEnd() throws {
        for clip in try Clip.all() {
            let x = try clip.samples(pad: 2)
            var meter = TakeMeter()
            var ends: [Double] = []
            var levels: [(t: Double, level: Double)] = []
            var i = 0
            while i < x.count {
                for r in meter.feed(Array(x[i..<min(i + 1600, x.count)])) {
                    switch r {
                    case .endOfSpeech(let t): ends.append(t)
                    case .level(let t, let l): levels.append((t, l))
                    }
                }
                i += 1600
            }
            #expect(ends.count == 1, "\(clip.id): \(ends)")
            if let end = ends.first {
                #expect(end - clip.end_s >= 0.6 && end - clip.end_s <= 0.8, "\(clip.id): ended \(end - clip.end_s) s after its true end")
            }
            // Twenty levels a second; loud while he speaks, nothing in the quiet after.
            #expect(levels.count == Int(Double(x.count) / 16000 * 20))
            #expect(levels.filter { $0.t <= clip.end_s }.map(\.level).max() ?? 0 > 0.5, "\(clip.id)")
            #expect(levels.filter { $0.t > Double(x.count) / 16000 - 1.5 }.allSatisfy { $0.level == 0 }, "\(clip.id)")
        }
    }
}
