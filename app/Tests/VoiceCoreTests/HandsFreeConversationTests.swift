import Foundation
import Testing
@testable import VoiceCore

/// A hands-free listener whose speech events the test sends.
@MainActor
final class FakeWatcher: SpeechWatching {
    var onSpeech: ((SpeechEvent.Kind) -> Void)?
    var transcript: String
    var watching = false
    var began = 0
    var rearmed = 0
    /// Holds speech to text open: `end()` waits until `release()`.
    var hold = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    init(_ t: String) { transcript = t }
    func startWatching() throws { watching = true }
    func stopWatching() { watching = false }
    func rearm() { rearmed += 1 }
    func begin() async throws { began += 1 }
    func end() async throws -> String {
        if hold { await withCheckedContinuation { waiters.append($0) } }
        return transcript
    }
    func release() {
        hold = false
        let w = waiters; waiters = []; w.forEach { $0.resume() }
    }
    func cancel() {}
    func hear(_ k: SpeechEvent.Kind) { onSpeech?(k) }
}

@MainActor
@Suite struct HandsFreeConversationTests {
    func handsFree(_ model: FakeModel, _ speaker: FakeSpeaker, _ watcher: FakeWatcher) async -> Conversation {
        let c = Conversation(model: model, systemPrompt: "S", listener: FakeListener("unused"), speaker: speaker, watcher: watcher)
        c.setLevel(.handsFree)
        await c.press()  // the pause control, from paused: listen
        return c
    }

    @Test func theLoopGoesListeningThinkingSpeakingListening() async {
        let speaker = FakeSpeaker()
        speaker.hold = true
        let watcher = FakeWatcher("Hello there.")
        let c = await handsFree(FakeModel(["Hi. ", "How are you?"], delay: .milliseconds(20)), speaker, watcher)
        var states: [TurnState] = []
        c.onState = { states.append($0) }
        #expect(c.phase == .waiting && c.state == .listening && watcher.watching)
        watcher.hear(.started)
        await until { c.phase == .hearing }
        #expect(watcher.began == 1)
        watcher.hear(.ended)
        await until { !speaker.said.isEmpty }
        speaker.playOne()
        #expect(c.state == .speaking)
        await until { speaker.said.count == 2 }
        speaker.hold = false
        speaker.playAll()
        await until { c.phase == .waiting }
        #expect(states == [.thinking, .speaking, .listening])
        #expect(c.memory.exchanges == [.init(said: "Hello there.", reply: "Hi. How are you?")])
        #expect(watcher.watching)  // the microphone stays on between turns
    }

    @Test func speechWhileThinkingOrSpeakingOrInTheTailStartsNoTurn() async {
        let speaker = FakeSpeaker()
        speaker.hold = true
        let watcher = FakeWatcher("Tell me something.")
        let model = FakeModel(["One. ", "Two."], delay: .milliseconds(150))
        let c = await handsFree(model, speaker, watcher)
        c.tail = 60  // never over within this test
        watcher.hear(.started)
        await until { c.phase == .hearing }
        watcher.hear(.ended)
        await until { c.phase == .thinking }
        watcher.hear(.started)  // while thinking
        watcher.hear(.ended)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(c.phase == .thinking)
        await until { !speaker.said.isEmpty }
        speaker.playOne()
        #expect(c.phase == .speaking)
        watcher.hear(.started)  // its own voice, heard while speaking
        watcher.hear(.ended)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(c.phase == .speaking)
        #expect(watcher.began == 1)
        await until { speaker.said.count == 2 }
        speaker.hold = false
        speaker.playAll()
        await until { c.phase == .waiting }
        watcher.hear(.started)  // within the tail after the voice ends
        try? await Task.sleep(for: .milliseconds(30))
        #expect(c.phase == .waiting)
        #expect(watcher.began == 1)
        #expect(watcher.rearmed == 0)
    }

    @Test func speechAfterTheTailStartsATurn() async {
        let watcher = FakeWatcher("Tell me something.")
        let c = await handsFree(FakeModel(["One."]), FakeSpeaker(), watcher)
        watcher.hear(.started)
        await until { c.phase == .hearing }
        watcher.hear(.ended)
        await until { watcher.rearmed == 1 }
        #expect(watcher.rearmed == 1)  // the detector forgets what it heard of its own voice
        watcher.hear(.started)  // after the tail
        await until { c.phase == .hearing }
        #expect(c.phase == .hearing)
        #expect(watcher.began == 2)
    }

    @Test func thePauseControlDuringSpeakingRunsStop() async {
        let speaker = FakeSpeaker()
        speaker.hold = true
        let watcher = FakeWatcher("Talk to me.")
        let model = FakeModel(["First sentence. ", "Second sentence. ", "Third."], delay: .milliseconds(100), holdOpen: true)
        let c = await handsFree(model, speaker, watcher)
        var record: TurnRecord?
        c.onTurnEnd = { record = $0 }
        watcher.hear(.started)
        await until { c.phase == .hearing }
        watcher.hear(.ended)
        await until { !speaker.said.isEmpty }
        speaker.playOne()
        #expect(c.phase == .speaking)
        await c.press()  // pause
        #expect(c.phase == .idle && c.paused)
        #expect(speaker.stopped)
        await until { model.cancelled }
        #expect(model.cancelled)
        #expect(record?.stopped == true)
        #expect(c.memory.exchanges == [.init(said: "Talk to me.", reply: "First sentence. …")])
        #expect(!watcher.watching)  // the microphone is off
        await c.press()  // play: listening again
        #expect(c.phase == .waiting && watcher.watching)
    }

    @Test func thePauseControlWhileListeningTurnsTheMicrophoneOffAndOn() async {
        let watcher = FakeWatcher("x")
        let c = await handsFree(FakeModel(["y."]), FakeSpeaker(), watcher)
        await c.press()
        #expect(c.phase == .idle && !watcher.watching)
        await c.press()
        #expect(c.phase == .waiting && watcher.watching)
    }

    @Test func anEmptyTranscriptReturnsToListeningSilently() async {
        let speaker = FakeSpeaker()
        let watcher = FakeWatcher("  ")
        let c = await handsFree(FakeModel(["x."]), speaker, watcher)
        watcher.hear(.started)
        await until { c.phase == .hearing }
        watcher.hear(.ended)
        await until { c.phase == .waiting }
        #expect(c.phase == .waiting)
        #expect(speaker.said.isEmpty)
        #expect(c.memory.exchanges.isEmpty)
    }

    @Test func levelOneStillRunsClickToTalkAndIgnoresSpeechEvents() async {
        let speaker = FakeSpeaker()
        let watcher = FakeWatcher("unused")
        let c = Conversation(model: FakeModel(["Hi."]), systemPrompt: "S", listener: FakeListener("Hello."), speaker: speaker, watcher: watcher)
        c.setLevel(.handsFree)
        c.setLevel(.clickToTalk)
        #expect(c.level == .clickToTalk)
        watcher.hear(.started)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(c.phase == .idle && !watcher.watching)
        await c.press()
        #expect(c.state == .listening)
        watcher.hear(.ended)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(c.state == .listening)  // only Stop ends his turn at level 1
        await c.press()
        await c.waitUntilIdle()
        #expect(c.memory.exchanges == [.init(said: "Hello.", reply: "Hi.")])
        #expect(watcher.began == 0)
    }

    @Test func changingLevelWaitsUntilTheTurnIsOver() async {
        let speaker = FakeSpeaker()
        speaker.hold = true
        let watcher = FakeWatcher("Hi.")
        let c = await handsFree(FakeModel(["Hello."]), speaker, watcher)
        watcher.hear(.started)
        await until { c.phase == .hearing }
        watcher.hear(.ended)
        await until { !speaker.said.isEmpty }
        speaker.playOne()
        c.setLevel(.clickToTalk)
        #expect(c.level == .handsFree)
        speaker.hold = false
        speaker.playAll()
        await until { c.level == .clickToTalk }
        #expect(c.phase == .idle && !watcher.watching)
    }

    @Test func theLevelsArePresetsOfOneTable() {
        let events: [TurnEvent] = [.press, .speechStarted, .speechEnded, .turnOver]
        let phases: [Phase] = [.idle, .waiting, .hearing, .thinking, .speaking]
        for p in phases {
            for e in events {
                // Level 3 is level 2 except speech starting while thinking or speaking (InterruptConversationTests).
                if !(e == .speechStarted && (p == .thinking || p == .speaking)) {
                    #expect(TurnTable.action(p, e, level: .interrupt) == TurnTable.action(p, e, level: .handsFree))
                }
                if e == .speechStarted || e == .speechEnded {
                    #expect(TurnTable.action(p, e, level: .clickToTalk) == .ignore)
                }
            }
        }
        #expect(TurnTable.action(.thinking, .speechStarted, level: .handsFree) == .ignore)
        #expect(TurnTable.action(.speaking, .speechStarted, level: .handsFree) == .ignore)
        #expect(TurnTable.action(.waiting, .speechStarted, level: .handsFree) == .talk)
        #expect(TurnTable.action(.hearing, .speechEnded, level: .handsFree) == .endTurn)
        #expect(TurnTable.action(.speaking, .press, level: .handsFree) == .pause)
    }
}

/// The turn rule on hand-made frames, with a stand-in turn model.
@Suite struct TurnTimerTests {
    /// Runs voice/quiet runs of 32 ms frames; returns the events and the times the turn model was asked.
    func frames(_ pattern: [(Bool, Double)], answer: Bool) -> (events: [SpeechEvent], asked: [Double]) {
        var asked: [Double] = []
        var t = TurnTimer { _, now in asked.append(now); return answer }
        var at = 0.0, out: [SpeechEvent] = []
        for (voice, secs) in pattern {
            for _ in 0..<Int((secs / 0.032).rounded()) {
                if let e = t.frame(voice: voice, start: at, end: at + 0.032) { out.append(e) }
                at += 0.032
            }
        }
        return (out, asked)
    }

    @Test func speechShorterThanTheMinimumStartsNoTurn() {
        let r = frames([(false, 0.5), (true, 0.224), (false, 5.0)], answer: true)
        #expect(r.events.isEmpty)
        #expect(r.asked.isEmpty)
    }

    /// A yes at 0.2 s of quiet ends the turn there: at where the quiet began, decided at the asking frame.
    @Test func aYesAtAFifthOfASecondEndsTheTurnThere() {
        let r = frames([(false, 0.512), (true, 1.024), (false, 5.0)], answer: true)
        #expect(r.events.count == 2)
        #expect(r.events[0].kind == .started && abs(r.events[0].at - 0.512) < 1e-9 && r.events[0].decided < 0.512 + 0.35)
        #expect(r.events[1].kind == .ended && abs(r.events[1].at - 1.536) < 1e-9)
        #expect(abs(r.events[1].decided - (1.536 + 0.224)) < 1e-6)  // the first frame end at or past 0.2 s
        #expect(r.asked.count == 1)
    }

    /// A no waits; with no more speech the turn ends at the 4 s fallback, and the model was asked once.
    @Test func aNoThenFourSecondsOfQuietEndsItAtFour() {
        let r = frames([(false, 0.512), (true, 1.024), (false, 5.0)], answer: false)
        #expect(r.events.count == 2)
        #expect(r.events[1].kind == .ended && abs(r.events[1].at - 1.536) < 1e-9)
        #expect(abs(r.events[1].decided - (1.536 + 4.0)) < 1e-6)  // the first frame end at or past 4 s (125 frames)
        #expect(r.asked.count == 1)
    }

    /// Speech after a no keeps the turn open: the next quiet asks again, and only it can end the turn.
    @Test func speechResumingAfterANoKeepsTheTurnOpen() {
        let r = frames([(false, 0.512), (true, 1.024), (false, 1.0), (true, 0.512), (false, 5.0)], answer: false)
        #expect(r.events.map(\.kind) == [.started, .ended])
        #expect(abs(r.events[1].at - (0.512 + 1.024 + 0.992 + 0.512)) < 1e-6)
        #expect(r.asked.count == 2)
    }
}
