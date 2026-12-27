import Foundation
import Testing
@testable import VoiceAudio
import VoiceCore

/// The detector on the experiments' rendered clips, against each clip's true end in clips.json.
/// Whether a turn ends at a break inside a clip is Smart Turn's call, and on a synthetic voice it often hears a comma or a
/// sentence's end as complete (Python's Smart Turn answers the same; ModelTests). A person's own pauses are their clips'
/// question (experiments/turn/app-check.md), so these tests hold only what does not depend on that call.
@Suite struct EndOfSpeechTests {
    /// Each clip starts a turn at its speech, starts none in the quiet after it, and its last turn ends after its
    /// true end, within the 4 s fallback plus a frame.
    @Test func everyClipIsHeardAndItsLastTurnEndsWithinTheFallback() throws {
        let clips = try Clip.all()
        #expect(clips.count == 50)
        var delays: [Double] = [], split = 0
        for c in clips {
            let events = run(try detector(), try c.samples(pad: 5))
            let starts = events.filter { $0.kind == .started }
            #expect(!starts.isEmpty, "\(c.id) started no turn")
            #expect(starts.allSatisfy { $0.at < c.end_s }, "\(c.id) started a turn in the quiet after it")
            let end = try #require(events.last { $0.kind == .ended }, "\(c.id) never ended")
            #expect(end.decided >= c.end_s - 0.05, "\(c.id)'s last turn ended before its true end")
            #expect(end.decided - c.end_s <= EndOfSpeech.fallback + 0.2, "\(c.id) ended \(end.decided - c.end_s) s after its true end")
            delays.append(end.decided - c.end_s)
            if starts.count > 1 { split += 1 }
        }
        print("rendered clips: end delay median \(delays.sorted()[delays.count / 2]) s, \(delays.filter { $0 < 1 }.count) of \(delays.count) under 1 s; \(split) split at a break inside")
    }
}
