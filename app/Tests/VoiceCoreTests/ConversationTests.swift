import Foundation
import Testing
@testable import VoiceCore
import VoiceTestSupport

@MainActor
final class FakeListener: Listening {
    var transcript: String
    init(_ t: String) { transcript = t }
    func begin() async throws {}
    func end() async throws -> String { transcript }
    func cancel() {}
}

/// A voice that "plays" each sentence after a short delay, or holds until released.
@MainActor
final class FakeSpeaker: Speaking {
    var onStart: (() -> Void)?
    var spoken: [String] = []
    var said: [String] = []
    /// The voice each sentence was said in.
    var voices: [String?] = []
    var stopped = false
    var hold = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var queue: [String] = []

    func reset() { spoken = []; said = []; voices = []; stopped = false }
    func say(_ s: String, voice: String?) {
        said.append(s)
        voices.append(voice)
        queue.append(s)
        if !hold { playAll() }
    }
    func playAll() {
        for s in queue {
            if spoken.isEmpty { onStart?() }
            spoken.append(s)
        }
        queue = []
        let w = waiters; waiters = []; w.forEach { $0.resume() }
    }
    /// Plays only the first queued sentence and keeps the rest pending.
    func playOne() {
        guard !queue.isEmpty else { return }
        let s = queue.removeFirst()
        if spoken.isEmpty { onStart?() }
        spoken.append(s)
    }
    func finish() async {
        if queue.isEmpty && !hold { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func stop() {
        stopped = true
        queue = []
        let w = waiters; waiters = []; w.forEach { $0.resume() }
    }
}

/// A model that streams given pieces, optionally waiting before each, and records cancellation.
final class FakeModel: LanguageModel, @unchecked Sendable {
    let pieces: [String]
    let delay: Duration
    /// Keeps the first reply's stream open after its last piece until it is cancelled, so a test that presses Stop
    /// mid-reply never races the reply's own end (on a busy machine the pieces can run out before Stop, and then
    /// nothing is cancelled). Later replies finish as usual.
    let holdOpen: Bool
    private var replies = 0
    var cancelled = false
    var lastMessages: [ChatMessage] = []
    init(_ pieces: [String], delay: Duration = .zero, holdOpen: Bool = false) {
        self.pieces = pieces; self.delay = delay; self.holdOpen = holdOpen
    }

    func reply(to messages: [ChatMessage], tools: [ToolSpec]) -> AsyncThrowingStream<ModelEvent, Error> {
        lastMessages = messages
        replies += 1
        let pieces = pieces, delay = delay, holdOpen = holdOpen && replies == 1
        return AsyncThrowingStream { c in
            let t = Task {
                for p in pieces {
                    if delay > .zero { try? await Task.sleep(for: delay) }
                    if Task.isCancelled { c.finish(throwing: CancellationError()); return }
                    c.yield(.text(p))
                }
                if !holdOpen { c.finish() }
            }
            c.onTermination = { [weak self] r in
                t.cancel()
                if case .cancelled = r { self?.cancelled = true }
            }
        }
    }
}

@MainActor
func until(_ cond: () -> Bool, timeout: Double = hangGuard) async {
    let end = Date().addingTimeInterval(timeout)
    while !cond() && Date() < end { try? await Task.sleep(for: .milliseconds(2)) }
}

@MainActor
@Suite struct ConversationTests {
    @Test func goesIdleListeningThinkingSpeakingIdle() async {
        let speaker = FakeSpeaker()
        speaker.hold = true
        let model = FakeModel(["Hi Sam. ", "Nice to meet you."], delay: .milliseconds(20))
        let c = Conversation(model: model, systemPrompt: "S", listener: FakeListener("My name is Sam."), speaker: speaker)
        var states: [TurnState] = []
        c.onState = { states.append($0) }
        #expect(c.state == .idle)
        await c.press()
        #expect(c.state == .listening)
        await c.press()
        #expect(c.state == .thinking)
        await until { !speaker.said.isEmpty }
        speaker.playOne()
        #expect(c.state == .speaking)
        await until { speaker.said.count == 2 }
        speaker.hold = false
        speaker.playAll()
        await c.waitUntilIdle()
        #expect(states == [.listening, .thinking, .speaking, .idle])
        #expect(c.memory.exchanges == [.init(said: "My name is Sam.", reply: "Hi Sam. Nice to meet you.")])
        #expect(model.lastMessages.first == ChatMessage(.system, "S"))
    }

    @Test func anEmptyTranscriptReturnsToIdleSilently() async {
        let speaker = FakeSpeaker()
        let c = Conversation(model: FakeModel(["x."]), systemPrompt: "S", listener: FakeListener("  "), speaker: speaker)
        await c.press()
        await c.press()
        #expect(c.state == .idle)
        #expect(speaker.said.isEmpty)
        #expect(c.memory.exchanges.isEmpty)
    }

    @Test func stopWhileThinkingCancelsTheStreamAndKeepsHisTurnWithNoReply() async {
        let speaker = FakeSpeaker()
        // Sends nothing and stays open until it is cancelled, so he always presses Stop while it is thinking; that no
        // text reaches the voice after a Stop is checked in the speaking test below.
        let model = FakeModel([], holdOpen: true)
        let c = Conversation(model: model, systemPrompt: "S", listener: FakeListener("Tell me a story."), speaker: speaker)
        await c.press()
        await c.press()
        #expect(c.state == .thinking)
        await c.press()  // Stop
        #expect(c.state == .idle)
        await until { model.cancelled }
        #expect(model.cancelled)
        #expect(speaker.stopped)
        #expect(c.memory.exchanges == [.init(said: "Tell me a story.", reply: nil)])
    }

    @Test func stopWhileSpeakingSilencesTheVoiceEndsTheStreamAndKeepsWhatWasSpoken() async {
        let speaker = FakeSpeaker()
        speaker.hold = true
        let model = FakeModel(["First sentence. ", "Second sentence. ", "Third", " sentence."], delay: .milliseconds(100),
                              holdOpen: true)
        let c = Conversation(model: model, systemPrompt: "S", listener: FakeListener("Talk to me."), speaker: speaker)
        var record: TurnRecord?
        c.onTurnEnd = { record = $0 }
        await c.press()
        await c.press()
        await until { !speaker.said.isEmpty }
        speaker.playOne()
        #expect(c.state == .speaking)
        await c.press()  // Stop
        #expect(c.state == .idle)
        #expect(speaker.stopped)
        await until { model.cancelled }
        #expect(model.cancelled)
        #expect(record?.stopped == true)
        #expect(c.memory.exchanges == [.init(said: "Talk to me.", reply: "First sentence. …")])
        let saidAtStop = speaker.said.count
        try? await Task.sleep(for: .milliseconds(400))
        #expect(speaker.said.count == saidAtStop)  // the stream sends nothing more after Stop
    }

    @Test func changingTheModelClearsMemory() async {
        let c = Conversation(model: FakeModel(["Hi."]), systemPrompt: "S", listener: FakeListener("Hello."), speaker: FakeSpeaker())
        await c.press()
        await c.press()
        await c.waitUntilIdle()
        #expect(c.memory.exchanges.count == 1)
        c.setModel(FakeModel(["Hey."]))
        #expect(c.memory.exchanges.isEmpty)
    }

    @Test func memoryIsSentWithTheNextTurn() async {
        let model = FakeModel(["Hi Sam."])
        let listener = FakeListener("My name is Sam.")
        let c = Conversation(model: model, systemPrompt: "S", listener: listener, speaker: FakeSpeaker())
        await c.press(); await c.press(); await c.waitUntilIdle()
        listener.transcript = "What is my name?"
        await c.press(); await c.press(); await c.waitUntilIdle()
        #expect(model.lastMessages.map(\.content) == ["S", "My name is Sam.", "Hi Sam.", "What is my name?"])
    }
}
