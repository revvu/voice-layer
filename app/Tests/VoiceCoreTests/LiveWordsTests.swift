import Foundation
import Testing
@testable import VoiceCore
import VoiceLink

/// Live words (`voice listen --live`, docs/voice-layer-apps.md): words while the person talks, in scratch-ear's line
/// format, with its rules for confirmed and volatile text. The pieces below are as Parakeet Unified's 640 ms tier
/// streamed "Let's make points A, B" in Samantha's voice (3D Scratch's scratch-ear tests).
struct LiveWordsTests {
    static let letsMake = [LivePiece(text: " Let's", start: 0.80, end: 0.88), LivePiece(text: " make", start: 0.88, end: 0.96)]

    /// The line format an app reads: keys, order and types.
    @Test func anUpdateLineHasScratchEarsFormat() throws {
        var u = LiveWords()
        u.add(LiveHeard(pieces: Self.letsMake, decodedUntil: 1.12))
        let json = u.line(final: false).json(t: 1.281)
        #expect(json == #"{"t":1.281,"confirmed":"Let's make","volatile":"","words":[{"w":"Let's","start":0.800,"end":0.880},{"w":"make","start":0.880,"end":0.960}],"final":false}"#)
    }

    /// The newest word stays volatile until the decoder reads 0.16 s past it or another word begins; confirmed text
    /// only grows, and the final line confirms everything.
    @Test func theNewestWordIsVolatileUntilDecodedPast() {
        var u = LiveWords()
        u.add(LiveHeard(pieces: Self.letsMake + [LivePiece(text: " point", start: 1.04, end: 1.12)], decodedUntil: 1.12))
        #expect(u.line(final: false).confirmed == "Let's make")
        #expect(u.line(final: false).volatile == "point")

        u.add(LiveHeard(pieces: [LivePiece(text: "s", start: 1.20, end: 1.28), LivePiece(text: " A", start: 1.44, end: 1.52)], decodedUntil: 1.68))
        #expect(u.line(final: false).confirmed == "Let's make points A")
        #expect(u.line(final: false).volatile == "")

        u.add(LiveHeard(pieces: [LivePiece(text: ",", start: 1.68, end: 1.76), LivePiece(text: " B", start: 2.00, end: 2.08)], decodedUntil: 2.08))
        #expect(u.line(final: false).confirmed == "Let's make points A,")
        #expect(u.line(final: false).volatile == "B")
        #expect(u.line(final: true).confirmed == "Let's make points A, B")
        #expect(u.line(final: true).volatile == "")
    }

    /// The bug that printed "radius2": the model can emit the word boundary as a lone space piece.
    @Test func aLoneSpacePieceStartsTheNextWord() {
        var u = LiveWords()
        u.add(LiveHeard(pieces: [LivePiece(text: " radius", start: 2.0, end: 2.1), LivePiece(text: " ", start: 2.1, end: 2.2),
                                 LivePiece(text: "2", start: 2.2, end: 2.3)], decodedUntil: 3.0))
        #expect(u.texts == ["radius", "2"])
    }

    /// "label it A B C" said without commas comes out as "ABC"; each letter is a word, but "iPad" stays one.
    @Test func aRunOfCapitalsSplitsIntoLetters() {
        var u = LiveWords()
        u.add(LiveHeard(pieces: [LivePiece(text: " it", start: 3.0, end: 3.1), LivePiece(text: " A", start: 3.3, end: 3.4),
                                 LivePiece(text: "B", start: 3.6, end: 3.7), LivePiece(text: "C", start: 3.9, end: 4.0)], decodedUntil: 5.0))
        #expect(u.texts == ["it", "A", "B", "C"])
        var v = LiveWords()
        v.add(LiveHeard(pieces: [LivePiece(text: " i", start: 0, end: 0.1), LivePiece(text: "Pad", start: 0.1, end: 0.2)], decodedUntil: 1))
        #expect(v.texts == ["iPad"])
    }

    /// Boosting's rescored text replaces the words at the end: with as many words, each keeps its times.
    @Test func rescoredTextKeepsTheWordsTimes() {
        var u = LiveWords()
        u.add(LiveHeard(pieces: [LivePiece(text: " point", start: 0.5, end: 0.7), LivePiece(text: " be", start: 0.9, end: 1.0)], decodedUntil: 2))
        u.replaceText(with: "point B")
        let line = u.line(final: true)
        #expect(line.confirmed == "point B")
        #expect(line.words == [VoiceLink.Word(w: "point", start: 0.5, end: 0.7), VoiceLink.Word(w: "B", start: 0.9, end: 1.0)])
    }

    /// `--boost FILE`: one word or phrase per line, blank lines skipped, spaces around each trimmed.
    @Test func aBoostFileIsOneTermPerLine() {
        #expect(VoiceLink.boostList("point\n\n  hexagon \r\nA\nlight blue\n") == ["point", "hexagon", "A", "light blue"])
        let r = VoiceLink.Request.parse(VoiceLink.Request(.listen, app: "Kestrel", live: true, boost: ["A", "point"]).line)
        #expect(r == .success(VoiceLink.Request(.listen, app: "Kestrel", live: true, boost: ["A", "point"])))
        #expect(VoiceLink.Request.parse(#"{"op":"listen","app":"K","boost":[1]}"#) == .failure(LinkError("boost: must be a list of strings")))
    }
}

/// Voice's side of a live listen: Attach feeds the take's samples to the streaming model as they arrive and sends a
/// line each time the words change, then the final line after stop.
@MainActor
struct AttachLiveTests {
    /// The streaming model's stand-in: each feed hands back the next scripted reading, the pieces of "Let's make
    /// points A, B" above; it records what it was fed and the words it was asked to boost.
    final class FakeLive: LiveTranscribing, @unchecked Sendable {
        let model = "parakeet-unified-640ms"
        let lock = NSLock()
        var readings: [LiveHeard] = [
            LiveHeard(pieces: LiveWordsTests.letsMake + [LivePiece(text: " point", start: 1.04, end: 1.12)], decodedUntil: 1.12),
            LiveHeard(pieces: [LivePiece(text: "s", start: 1.20, end: 1.28), LivePiece(text: " A", start: 1.44, end: 1.52)], decodedUntil: 1.68),
            LiveHeard(pieces: [LivePiece(text: ",", start: 1.68, end: 1.76), LivePiece(text: " be", start: 2.00, end: 2.08)], decodedUntil: 2.08),
        ]
        var rest = LiveHeard(pieces: [], decodedUntil: 2.4)
        var rescored: String? = "Let's make points A, B"
        var failFeed = false
        var fed = 0, finishes = 0, cancels = 0
        var prepared: [[String]] = [], begun: [[String]] = []

        func prepare(boost: [String]) async throws { lock.withLock { prepared.append(boost) } }
        func begin(boost: [String]) async throws { lock.withLock { begun.append(boost) } }
        func feed(_ samples: [Float]) async throws -> LiveHeard {
            try lock.withLock {
                if failFeed { throw LinkError("the model stopped") }
                fed += samples.count
                return readings.isEmpty ? LiveHeard(pieces: [], decodedUntil: 0) : readings.removeFirst()
            }
        }
        func finish() async throws -> (heard: LiveHeard, rescored: String?) {
            lock.withLock { finishes += 1; return (rest, rescored) }
        }
        func cancel() async { lock.withLock { cancels += 1 } }
    }

    func make() -> (Attach, AttachTests.FakeTaker, FakeLive) {
        let taker = AttachTests.FakeTaker()
        let live = FakeLive()
        let attach = Attach(taker: taker)
        attach.live = live
        attach.log = { _ in }
        return (attach, taker, live)
    }

    /// 100 ms of the take, as the frame sink hands it over.
    static let buffer = [Float](repeating: 0.01, count: 1600)

    func updates(_ c: AttachTests.Client) -> [[String: Any]] {
        c.got.compactMap(VoiceLink.object).filter { $0["event"] == nil }
    }

    /// Words go out while the take records; confirmed text only grows; the final line carries the rescored text,
    /// and the samples the model had not heard when stop came reach it before the final line.
    @Test func aLiveTakeSendsWordsWhileRecordingThenTheFinalLine() async throws {
        let (attach, taker, live) = make()
        let t = AttachTests()
        let (c, task) = t.open(attach, .init(.listen, app: "Scratch", live: true, boost: ["A", "B", "point"]))
        c.send(.start)
        try await t.sent(c, 2)
        let ready = try #require(c.got.first.flatMap(VoiceLink.object))
        #expect(ready["live"] as? Bool == true)
        #expect(ready["model"] as? String == "parakeet-unified-640ms")
        #expect(live.prepared == [["A", "B", "point"]] && live.begun == [["A", "B", "point"]])

        let feed = try #require(taker.onAudio)
        for _ in 0..<3 { feed(Self.buffer) }
        await until { updates(c).count >= 3 }
        let during = updates(c).map { $0["confirmed"] as? String ?? "?" }
        #expect(during == ["Let's make", "Let's make points A", "Let's make points A,"])
        #expect(updates(c).last?["volatile"] as? String == "be")
        #expect(updates(c).allSatisfy { $0["final"] as? Bool == false })

        // Stop comes with 0.2 s of the take not yet delivered to Attach.
        taker.recorded = [Float](repeating: 0.01, count: 3 * 1600 + 3200)
        c.send(.stop)
        c.send(.quit)
        c.input.finish()
        await task.value
        let final = try #require(updates(c).last)
        #expect(final["final"] as? Bool == true)
        #expect(final["confirmed"] as? String == "Let's make points A, B")
        #expect(final["volatile"] as? String == "")
        #expect(live.fed == taker.recorded.count)
        #expect(live.finishes == 1)
        #expect(taker.ends == 0 && taker.recordingEnds == 1)
    }

    /// A decode that fails ends the take with an error line in place of its final line; the listen stays open.
    @Test func aFailedDecodeEndsTheTakeWithAnErrorLine() async throws {
        let (attach, taker, live) = make()
        live.failFeed = true
        let t = AttachTests()
        let (c, task) = t.open(attach, .init(.listen, app: "Scratch", live: true))
        c.send(.start)
        try await t.sent(c, 2)
        let feed = try #require(taker.onAudio)
        feed(Self.buffer)
        c.send(.stop)
        try await t.sent(c, 3)
        #expect(c.got.last == VoiceLink.Event.error("speech to text: the model stopped"))
        #expect(attach.take == .idle)
        c.send(.quit)
        c.input.finish()
        await task.value
        #expect(live.finishes == 0 && live.cancels == 1)
    }

    /// Boosting works on live takes only, and a Voice without the streaming model refuses a live listen.
    @Test func boostWithoutLiveAndLiveWithoutAModelAreRefused() async {
        let (attach, _, _) = make()
        let t = AttachTests()
        // Each client's input ends at once, so a listen Voice wrongly kept open ends too and the test fails, never hangs.
        let (c, task) = t.open(attach, .init(.listen, app: "Scratch", boost: ["A"]))
        c.input.finish()
        await task.value
        #expect(c.got == [VoiceLink.Event.error("boost needs live: the words are boosted in live takes only")])
        attach.live = nil
        let (d, task2) = t.open(attach, .init(.listen, app: "Scratch", live: true))
        d.input.finish()
        await task2.value
        #expect(d.got == [VoiceLink.Event.error("live words are not available in this Voice")])
        #expect(attach.openListens == 0)
    }

    /// A listen that ends without quit drops its live take: the model forgets it and nothing more is sent.
    @Test func aDroppedLiveListenCancelsTheModelsTake() async throws {
        let (attach, taker, live) = make()
        let t = AttachTests()
        let (c, task) = t.open(attach, .init(.listen, app: "Scratch", live: true))
        c.send(.start)
        try await t.sent(c, 2)
        c.input.finish()
        await task.value
        await until { live.cancels == 1 }
        #expect(live.cancels == 1 && live.finishes == 0)
        #expect(taker.cancels == 1)
        #expect(attach.take == .idle)
    }
}
