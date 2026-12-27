import Foundation
import Testing
@testable import VoiceCore
import VoiceLink

/// Attaching an app (docs/voice-layer-apps.md, "Attach an app"): an app's listen over the link, its takes, and the
/// one-microphone rule with them. The goal of the attach part: `voice listen --app NAME` takes start, stop and quit
/// (and toggle, the one input an app maps to talk) and gets scratch-ear's lines, part 1 sending only the final line;
/// while a listen is open the hotkey, the Talk button and dictation wait.
@MainActor
struct AttachTests {
    /// The audio side, standing in for the microphone and Parakeet: it records what Attach asked of it and hands
    /// back a fixed transcript, the experiments' clip s01's sentence with word times, for Attach to send on.
    final class FakeTaker: ListenTaking {
        let model = "parakeet-tdt-0.6b-v2"
        var begins = 0, ends = 0, cancels = 0
        var failBegin = false
        var heard = ListenTranscript(text: "Hey, good morning! How's it going?", words: [
            .init(w: "Hey,", start: 0.24, end: 0.48), .init(w: "good", start: 0.56, end: 0.8),
            .init(w: "morning!", start: 0.8, end: 1.2), .init(w: "How's", start: 1.44, end: 1.68),
            .init(w: "it", start: 1.68, end: 1.76), .init(w: "going?", start: 1.76, end: 2.16),
        ])
        var onAudio: (@MainActor ([Float]) -> Void)?
        func begin(onAudio: @escaping @MainActor ([Float]) -> Void) async throws {
            begins += 1
            if failBegin { throw LinkError("no input device") }
            self.onAudio = onAudio
        }
        func end() async throws -> ListenTranscript { ends += 1; return heard }
        /// What a live take recorded: endRecording hands it back whole.
        var recorded: [Float] = []
        var recordingEnds = 0
        func endRecording() throws -> [Float] { recordingEnds += 1; return recorded }
        func cancel() { cancels += 1 }
    }

    /// One client connection: lines it sends, lines Voice sent back, and whether Voice closed it.
    final class Client {
        let lines: AsyncStream<String>
        let input: AsyncStream<String>.Continuation
        var got: [String] = []
        var closed = false
        init() { (lines, input) = AsyncStream.makeStream(of: String.self) }
        func send(_ op: VoiceLink.Op) { input.yield(VoiceLink.Request(op).line) }
        var events: [String] { got.compactMap { VoiceLink.object($0)?["event"] as? String ?? "update" } }
    }

    func make(mic: @escaping () -> MicOwner = { .nobody }) -> (Attach, FakeTaker) {
        let taker = FakeTaker()
        let attach = Attach(taker: taker)
        attach.mic = mic
        attach.log = { _ in }
        return (attach, taker)
    }

    /// Opens a connection whose first line is `first`; the serving task ends when Voice closes it.
    func open(_ attach: Attach, _ first: VoiceLink.Request) -> (Client, Task<Void, Never>) {
        let c = Client()
        c.input.yield(first.line)
        let task = Task { await attach.serve(lines: c.lines, send: { c.got.append($0) }, close: { c.closed = true }) }
        return (c, task)
    }

    /// Waits until Voice has sent `n` lines on `c`; fewer by then fails the test, before any of them
    /// is read.
    func sent(_ c: Client, _ n: Int, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        await until { c.got.count >= n }
        try #require(c.got.count >= n, "Voice sent \(c.got.count) of \(n) lines", sourceLocation: sourceLocation)
    }

    @Test func aListenTakesStartStopAndQuitAndSendsTheFinalLine() async throws {
        let (attach, taker) = make()
        let (c, task) = open(attach, .init(.listen, app: "Kestrel"))
        c.send(.start)
        try await sent(c, 2)
        #expect(attach.take == .recording)
        #expect(attach.takeApp == "Kestrel")
        c.send(.stop)
        c.send(.quit)
        await task.value
        #expect(c.events == ["ready", "start", "update"])
        #expect(c.closed)
        #expect(taker.begins == 1 && taker.ends == 1)
        #expect(attach.take == .idle)
        let final = try #require(c.got.dropFirst(2).first.flatMap(VoiceLink.object))
        #expect(final["confirmed"] as? String == "Hey, good morning! How's it going?")
        #expect(final["volatile"] as? String == "")
        #expect(final["final"] as? Bool == true)
        let words = try #require(final["words"] as? [[String: Any]])
        #expect(words.map { $0["w"] as? String } == ["Hey,", "good", "morning!", "How's", "it", "going?"])
        #expect(words.first?["start"] as? Double == 0.24)
        #expect(words.last?["end"] as? Double == 2.16)
        let ready = try #require(c.got.first.flatMap(VoiceLink.object))
        #expect(ready["live"] as? Bool == false)
    }

    /// Voice knows no app's button: an app maps whatever input it likes to toggle. One toggle starts a take, the
    /// next sends it.
    @Test func toggleStartsATakeAndTheNextToggleSendsIt() async throws {
        let (attach, _) = make()
        let (c, task) = open(attach, .init(.listen, app: "Kestrel"))
        c.send(.toggle)
        try await sent(c, 2)
        #expect(attach.take == .recording)
        c.send(.toggle)
        try await sent(c, 3)
        #expect(attach.take == .idle)
        #expect(c.events == ["ready", "start", "update"])
        c.send(.quit)
        await task.value
    }

    @Test func quitWhileRecordingSendsTheFinalLineThenCloses() async {
        let (attach, taker) = make()
        let (c, task) = open(attach, .init(.listen, app: "Kestrel"))
        c.send(.start)
        c.send(.quit)
        await task.value
        #expect(c.events == ["ready", "start", "update"])
        #expect(taker.ends == 1)
        #expect(c.closed)
    }

    @Test func aListenThatEndsWithoutQuitDropsItsTake() async throws {
        let (attach, taker) = make()
        let (c, task) = open(attach, .init(.listen, app: "Kestrel"))
        c.send(.start)
        try await sent(c, 2)
        c.input.finish()
        await task.value
        #expect(taker.cancels == 1 && taker.ends == 0)
        #expect(attach.take == .idle)
        #expect(c.events == ["ready", "start"])
    }

    // MARK: - One microphone

    /// While dictation or the conversation holds the microphone, an app's start is refused with an error line and its
    /// listen stays open: its next start, once the microphone is free, works.
    @Test func aStartWaitsWhileAnotherTakeHoldsTheMicrophone() async throws {
        var holder = MicOwner.dictation
        let (attach, taker) = make(mic: { holder })
        let (c, task) = open(attach, .init(.listen, app: "Kestrel"))
        c.send(.start)
        try await sent(c, 2)
        #expect(attach.take == .idle && taker.begins == 0)
        #expect(VoiceLink.object(c.got.last ?? "")?["message"] as? String == "dictation holds the microphone")
        holder = .conversation
        c.send(.toggle)
        try await sent(c, 3)
        #expect(VoiceLink.object(c.got.last ?? "")?["message"] as? String == "the conversation holds the microphone")
        holder = .nobody
        c.send(.start)
        try await sent(c, 4)
        #expect(attach.take == .recording && taker.begins == 1)
        c.send(.quit)
        await task.value
    }

    @Test func aSecondAppWaitsForTheFirstAppsTake() async throws {
        let (attach, _) = make()
        let (first, t1) = open(attach, .init(.listen, app: "Kestrel"))
        let (second, t2) = open(attach, .init(.listen, app: "Heron"))
        first.send(.start)
        try await sent(first, 2)
        second.send(.start)
        try await sent(second, 2)
        #expect(attach.takeApp == "Kestrel")
        #expect(VoiceLink.object(second.got.last ?? "")?["message"] as? String == "Kestrel holds the microphone")
        first.send(.quit)
        second.send(.quit)
        await t1.value
        await t2.value
    }

    /// The other side of the rule: from a listen's ready until it closes, between takes too, the conversation's
    /// controls and the dictation key do nothing.
    @Test func whileAListenIsOpenTheConversationAndDictationWait() async throws {
        #expect(MicOwner(conversation: .idle, dictation: .idle, listen: true) == .listen)
        #expect(!MicOwner.listen.allows(.conversation))
        #expect(!MicOwner.listen.allows(.dictation))
        #expect(!MicOwner.listen.allows(.listen))
        #expect(MicOwner.nobody.allows(.listen))
        #expect(!MicOwner.conversation.allows(.listen))
        #expect(!MicOwner.dictation.allows(.listen))

        let (attach, _) = make()
        let dictation = Dictation(listener: DictationTests.FakeListener())
        dictation.appHolds = { attach.holds }
        dictation.log = { _ in }
        #expect(dictation.mic == .nobody)
        let (c, task) = open(attach, .init(.listen, app: "Kestrel"))
        try await sent(c, 1)
        #expect(dictation.mic == .listen)
        await dictation.tap()
        #expect(dictation.state == .idle)
        c.send(.start)
        try await sent(c, 2)
        #expect(dictation.mic == .listen)
        c.send(.stop)
        try await sent(c, 3)
        #expect(attach.take == .idle)
        #expect(dictation.mic == .listen)
        c.send(.quit)
        await task.value
        #expect(dictation.mic == .nobody)
    }

    /// A listen opened while a conversation turn records waits for that turn: the turn keeps the microphone, so its
    /// own Stop still ends it, and only then does the app's start begin a take.
    @Test func aListenOpenedDuringATurnWaitsAndTheTurnsStopStillWorks() async throws {
        #expect(MicOwner(conversation: .listening, dictation: .idle, listen: true) == .conversation)
        #expect(MicOwner.conversation.allows(.conversation))

        let rig = AppTurnsTests.Rig()
        let (attach, taker) = make()
        rig.turns.mic = { MicOwner(conversation: rig.conversation.state, dictation: .idle, listen: attach.holds) }
        attach.mic = { MicOwner(conversation: rig.conversation.state, dictation: .idle) }
        await rig.turns.press()
        #expect(rig.conversation.state == .listening)
        let (c, task) = open(attach, .init(.listen, app: "Kestrel"))
        try await sent(c, 1)
        c.send(.start)
        try await sent(c, 2)
        #expect(VoiceLink.object(c.got[1])?["message"] as? String == "the conversation holds the microphone")
        #expect(taker.begins == 0)
        await rig.turns.press()
        await until { rig.conversation.state == .idle }
        #expect(rig.conversation.state == .idle)
        c.send(.start)
        try await sent(c, 3)
        #expect(attach.take == .recording)
        c.send(.quit)
        await task.value
    }

    /// The conversation's start asks the microphone's permission, and an app's take can start while it waits: the
    /// turn then does not start once the permission comes, so one recording holds the microphone.
    @Test func aConversationStartWaitingOnPermissionYieldsToATakeThatStartedMeanwhile() async {
        let rig = AppTurnsTests.Rig()
        var holder = MicOwner.nobody
        rig.turns.mic = { holder }
        let permission = AsyncStream.makeStream(of: Bool.self)
        var asked = false
        rig.turns.mayListen = {
            asked = true
            var it = permission.stream.makeAsyncIterator()
            return await it.next() ?? false
        }
        let press = Task { await rig.turns.press() }
        await until { asked }
        holder = .listen
        permission.continuation.yield(true)
        await press.value
        #expect(rig.conversation.phase == .idle)
        #expect(rig.lines.last == "Voice: the conversation's start ignored: an attached app holds the microphone")
    }

    @Test func aTakeThatCannotStartSaysWhyAndFreesTheMicrophone() async throws {
        let (attach, taker) = make()
        taker.failBegin = true
        let (c, task) = open(attach, .init(.listen, app: "Kestrel"))
        c.send(.start)
        try await sent(c, 2)
        #expect(attach.take == .idle && attach.takeApp == nil)
        #expect(taker.cancels == 1)
        #expect(VoiceLink.object(c.got[1])?["message"] as? String == "the microphone did not start: no input device")
        c.send(.quit)
        await task.value
    }

    // MARK: - Levels and the pill

    /// With levels the app draws the waveform: level lines go to it and the pill has none; without, the pill keeps
    /// the newest nine. Six 100 ms buffers of a 220 Hz tone, as the sink hands them over, are twelve 50 ms windows.
    @Test func levelsGoToTheAppThatDrawsThemElseToThePill() async throws {
        let speech = (0..<1600).map { Float(0.3 * sin(Double($0) * 2 * .pi * 220 / 16000)) }
        for drawsItself in [true, false] {
            let (attach, taker) = make()
            let (c, task) = open(attach, .init(.listen, app: "Kestrel", levels: drawsItself))
            c.send(.start)
            try await sent(c, 2)
            #expect(attach.appDrawsWaveform == drawsItself)
            let feed = try #require(taker.onAudio)
            for _ in 0..<6 { feed(speech) }
            let levelLines = c.got.filter { VoiceLink.object($0)?["event"] as? String == "level" }
            if drawsItself {
                #expect(levelLines.count == 12)
                #expect(attach.levels.isEmpty)
            } else {
                #expect(levelLines.isEmpty)
                #expect(attach.levels.count == Attach.pillBars)
            }
            c.send(.quit)
            await task.value
            #expect(attach.levels.isEmpty && !attach.appDrawsWaveform)
        }
    }

    // MARK: - Status and say

    @Test func statusNamesTheMicrophoneAndTheListeningApp() async throws {
        let (attach, _) = make()
        attach.microphone = { "allowed" }
        let (c, task) = open(attach, .init(.status))
        await task.value
        let s = try #require(c.got.first.flatMap(VoiceLink.object))
        #expect(s["event"] as? String == "status")
        #expect(s["microphone"] as? String == "allowed")
        #expect(s["listening"] is NSNull)
        #expect(c.closed)

        let (listen, listening) = open(attach, .init(.listen, app: "Kestrel"))
        try await sent(listen, 1)
        let (asked, answered) = open(attach, .init(.status))
        await answered.value
        #expect(asked.got.first.flatMap(VoiceLink.object)?["listening"] as? String == "Kestrel")
        listen.send(.quit)
        await listening.value
    }

    @Test func sayAnswersOnceSpokenOrWithTheRefusal() async {
        let (attach, _) = make()
        var spoken: [String] = []
        var saidCount = 0
        attach.onSaid = { saidCount += 1 }
        attach.speak = { text, _ in spoken.append(text) }
        let (ok, t1) = open(attach, .init(.say, text: "Added milk."))
        await t1.value
        #expect(spoken == ["Added milk."])
        #expect(ok.events == ["said"])
        #expect(saidCount == 1 && !attach.saying)
        attach.speak = { _, _ in throw LinkError("the conversation holds the microphone; say waits for it") }
        let (refused, t2) = open(attach, .init(.say, text: "Added eggs."))
        await t2.value
        #expect(refused.got.first.flatMap(VoiceLink.object)?["message"] as? String == "the conversation holds the microphone; say waits for it")
    }

    @Test func aFirstLineThatIsNoRequestIsRefused() async {
        let (attach, _) = make()
        let c = Client()
        c.input.yield("start")
        await attach.serve(lines: c.lines, send: { c.got.append($0) }, close: { c.closed = true })
        #expect(c.events == ["error"])
        #expect(c.closed)
    }

    /// While a say plays, nothing else records or speaks: another say and an app's start are refused, dictation and
    /// the conversation's controls wait; once it ends they work again.
    @Test func whileASayPlaysNothingElseRecordsOrSpeaks() async throws {
        let (attach, taker) = make()
        let playing = AsyncStream.makeStream(of: Void.self)
        // A failed check leaves the test early: the say still ends, so no task waits on it forever.
        defer { playing.continuation.finish() }
        attach.speak = { _, _ in
            var it = playing.stream.makeAsyncIterator()
            await it.next()
        }
        let (say, saying) = open(attach, .init(.say, text: "Added milk."))
        await until { attach.saying }
        #expect(attach.holds)
        let (other, _) = open(attach, .init(.say, text: "Added eggs."))
        try await sent(other, 1)
        #expect(VoiceLink.object(other.got[0])?["message"] as? String == "another say is playing")
        let (c, task) = open(attach, .init(.listen, app: "Kestrel"))
        c.send(.start)
        try await sent(c, 2)
        #expect(VoiceLink.object(c.got[1])?["message"] as? String == "a say is playing")
        #expect(taker.begins == 0)
        playing.continuation.yield()
        await saying.value
        #expect(say.events == ["said"])
        c.send(.start)
        try await sent(c, 3)
        #expect(attach.take == .recording)
        c.send(.quit)
        await task.value
        #expect(!attach.holds)
    }
}
