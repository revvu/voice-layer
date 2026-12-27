import Foundation
import Testing
@testable import VoiceCore

/// A hands-free listener that also records whether the microphone was asked to hear him during replies (level 3).
@MainActor
final class InterruptWatcher: SpeechWatching {
    var onSpeech: ((SpeechEvent.Kind) -> Void)?
    var transcripts: [String]
    var watching = false
    var duringReplies: Bool?
    var began = 0
    var rearmed = 0
    /// Holds speech to text open: `end()` waits until `release()`, so the test, not elapsed time, decides when
    /// his turn's transcript is in (a stand-in that finishes after a fixed time races a busy machine).
    var hold = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    init(_ t: [String]) { transcripts = t }
    func startWatching() throws { try startWatching(duringReplies: false) }
    func startWatching(duringReplies: Bool) throws { watching = true; self.duringReplies = duringReplies }
    func stopWatching() { watching = false; duringReplies = nil }
    func rearm() { rearmed += 1 }
    func begin() async throws { began += 1 }
    func end() async throws -> String {
        let t = transcripts.isEmpty ? "" : transcripts.removeFirst()
        if hold { await withCheckedContinuation { waiters.append($0) } }
        return t
    }
    /// Lets every held `end()` return.
    func release() {
        hold = false
        let w = waiters; waiters = []; w.forEach { $0.resume() }
    }
    func cancel() {}
    func hear(_ k: SpeechEvent.Kind) { onSpeech?(k) }
}

@MainActor
@Suite struct InterruptConversationTests {
    func level3(_ model: FakeModel, _ speaker: FakeSpeaker, _ watcher: InterruptWatcher) async -> Conversation {
        let c = Conversation(model: model, systemPrompt: "S", listener: FakeListener("unused"), speaker: speaker, watcher: watcher)
        c.setLevel(.interrupt)
        await c.press()  // the pause control, from paused: listen
        return c
    }

    @Test func level3ListensThroughItsRepliesAndLevel2DoesNot() async {
        let w3 = InterruptWatcher(["x"])
        _ = await level3(FakeModel(["y."]), FakeSpeaker(), w3)
        #expect(w3.watching && w3.duringReplies == true)
        let w2 = InterruptWatcher(["x"])
        let c2 = Conversation(model: FakeModel(["y."]), systemPrompt: "S", listener: FakeListener("unused"), speaker: FakeSpeaker(), watcher: w2)
        c2.setLevel(.handsFree)
        await c2.press()
        #expect(w2.watching && w2.duringReplies == false)
    }

    @Test func speechWhileSpeakingStopsTheVoiceAndTheStreamAndStartsHisTurn() async {
        let speaker = FakeSpeaker()
        speaker.hold = true
        let watcher = InterruptWatcher(["Tell me a long story.", "Actually, stop. Tell me about Paris instead."])
        let model = FakeModel(["Once upon a time. ", "There was a lighthouse. ", "And a keeper. ", "The end."], delay: .milliseconds(60),
                              holdOpen: true)
        let c = await level3(model, speaker, watcher)
        var records: [TurnRecord] = []
        c.onTurnEnd = { records.append($0) }
        var states: [TurnState] = []
        c.onState = { states.append($0) }
        watcher.hear(.started)
        await until { c.phase == .hearing }
        watcher.hear(.ended)
        await until { !speaker.said.isEmpty }
        speaker.playOne()
        #expect(c.phase == .speaking)
        watcher.hear(.started)  // he talks over it, for at least the trigger's length (the detector decides that)
        await until { c.phase == .hearing }
        #expect(c.phase == .hearing && c.state == .listening)
        #expect(c.interrupted)
        #expect(speaker.stopped)
        await until { model.cancelled }
        #expect(model.cancelled)
        let saidAtCut = speaker.said
        try? await Task.sleep(for: .milliseconds(300))  // longer than the rest of the stream would take
        #expect(speaker.said == saidAtCut, "a text piece reached the voice after the cancel")
        #expect(watcher.began == 2)  // his turn started from the detector's start of speech
        #expect(records.count == 1 && records[0].stopped && records[0].interrupted)
        #expect(c.memory.exchanges == [.init(said: "Tell me a long story.", reply: "Once upon a time. …")])
        #expect(states == [.thinking, .speaking, .listening])
        // His interrupting turn runs as any other.
        speaker.hold = false
        watcher.hear(.ended)
        await until { c.memory.exchanges.count == 2 }
        #expect(c.memory.exchanges.last?.said == "Actually, stop. Tell me about Paris instead.")
        #expect(model.lastMessages.contains { $0.role == .assistant && $0.content == "Once upon a time. …" })
        await until { c.phase == .waiting }
        #expect(!c.interrupted)
    }

    @Test func speechWhileThinkingStopsTheStreamAndKeepsHisEarlierTurnWithNoReply() async {
        let speaker = FakeSpeaker()
        let watcher = InterruptWatcher(["What time is it?", "Never mind."])
        // Sends nothing and keeps the stream open until it is cancelled, so the test, not elapsed time, decides
        // that he talks while the model is still answering. With no text, `speaker.said.isEmpty` below always holds;
        // that no text reaches the voice after a cancel is checked in the speaking test's `saidAtCut`.
        let model = FakeModel([], holdOpen: true)
        let c = await level3(model, speaker, watcher)
        watcher.hear(.started)
        await until { c.phase == .hearing }
        watcher.hear(.ended)
        await until { c.phase == .thinking }
        await until { !model.lastMessages.isEmpty }  // the transcript is in and the model has been asked
        watcher.hear(.started)
        await until { c.phase == .hearing }
        await until { model.cancelled }
        #expect(model.cancelled && speaker.said.isEmpty)
        #expect(watcher.began == 2)
        #expect(c.memory.exchanges == [.init(said: "What time is it?", reply: nil)])
    }

    @Test func speechWhileHisTurnIsStillBeingTranscribedKeepsThatTurnWithNoReply() async {
        let speaker = FakeSpeaker()
        let watcher = InterruptWatcher(["What time is it?", "Never mind."])
        let model = FakeModel(["Noon."])
        let c = await level3(model, speaker, watcher)
        watcher.hear(.started)
        await until { c.phase == .hearing }
        watcher.hold = true
        watcher.hear(.ended)
        await until { c.phase == .thinking }
        watcher.hear(.started)  // speech to text has not finished his first turn yet: it is held
        await until { c.phase == .hearing }
        watcher.release()  // only now his first turn's transcript is in
        await until { !c.memory.exchanges.isEmpty }
        #expect(c.memory.exchanges == [.init(said: "What time is it?", reply: nil)])
        #expect(speaker.said.isEmpty && model.lastMessages.isEmpty)
        #expect(c.phase == .hearing)
    }

    @Test func speechAsTheReplyEndsStartsATurnAtOnceWithNoTail() async {
        let speaker = FakeSpeaker()
        let watcher = InterruptWatcher(["Hi.", "And you?"])
        let c = await level3(FakeModel(["Hello."]), speaker, watcher)
        watcher.hear(.started)
        await until { c.phase == .hearing }
        watcher.hear(.ended)
        await until { c.phase == .waiting && c.memory.exchanges.count == 1 }
        watcher.hear(.started)  // within level 2's tail
        await until { c.phase == .hearing }
        #expect(c.phase == .hearing && watcher.began == 2)
        try? await Task.sleep(for: .milliseconds(Int(c.tail * 1000) + 50))
        #expect(watcher.rearmed == 0)  // nothing to forget: its own voice is cancelled, not ignored
    }

    @Test func movingBetweenLevels2And3WhileListeningRestartsTheMicrophoneForTheNewLevel() async {
        let watcher = InterruptWatcher(["x"])
        let c = Conversation(model: FakeModel(["y."]), systemPrompt: "S", listener: FakeListener("unused"), speaker: FakeSpeaker(), watcher: watcher)
        c.setLevel(.handsFree)
        await c.press()
        #expect(watcher.duringReplies == false)
        c.setLevel(.interrupt)
        #expect(c.level == .interrupt && c.phase == .waiting && watcher.duringReplies == true)
        c.setLevel(.handsFree)
        #expect(c.level == .handsFree && c.phase == .waiting && watcher.duringReplies == false)
        c.setLevel(.clickToTalk)
        #expect(c.phase == .idle && !watcher.watching)
    }

    @Test func level3ChangesOnlyTheThinkingAndSpeakingRowsForSpeechStarting() {
        let events: [TurnEvent] = [.press, .speechStarted, .speechEnded, .turnOver]
        let phases: [Phase] = [.idle, .waiting, .hearing, .thinking, .speaking]
        for p in phases {
            for e in events {
                let changed = e == .speechStarted && (p == .thinking || p == .speaking)
                if changed {
                    #expect(TurnTable.action(p, e, level: .interrupt) == .interrupt)
                    #expect(TurnTable.action(p, e, level: .handsFree) == .ignore)
                } else {
                    #expect(TurnTable.action(p, e, level: .interrupt) == TurnTable.action(p, e, level: .handsFree))
                }
            }
        }
    }
}
