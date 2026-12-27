import Foundation
import Observation

public enum TurnState: String, Sendable, CaseIterable {
    case idle, listening, thinking, speaking
}

/// One listening session: speech to text over the microphone (or, in voice-check, a file).
@MainActor
public protocol Listening: AnyObject {
    func begin() async throws
    /// Finalizes and returns the transcript of everything heard since begin().
    func end() async throws -> String
    func cancel()
}

/// Hands-free listening (levels 2 and 3): the microphone stays on, a detector watches it, and each turn's
/// speech to text starts at the detected start of speech (begin()) and ends with the turn (end()).
@MainActor
public protocol SpeechWatching: Listening {
    /// Speech started or ended, on the main actor.
    var onSpeech: ((SpeechEvent.Kind) -> Void)? { get set }
    /// Turns the microphone and the detector on.
    func startWatching() throws
    /// The same; `duringReplies` (level 3) asks the microphone to keep hearing him while the voice plays: the app
    /// turns on the Mac's echo cancellation for it.
    func startWatching(duringReplies: Bool) throws
    /// Turns them off, and drops any turn in progress.
    func stopWatching()
    /// Forgets speech the detector may be in the middle of (its own voice, heard through the speakers).
    func rearm()
}

extension SpeechWatching {
    public func startWatching(duringReplies: Bool) throws { try startWatching() }
}

/// The voice: speaks sentences in the order given, starting each as soon as it is rendered.
@MainActor
public protocol Speaking: AnyObject {
    /// Called once per reply, when its first audio starts playing.
    var onStart: (() -> Void)? { get set }
    /// The sentences of this reply that have begun playing, in order.
    var spoken: [String] { get }
    /// Starts a new reply: forgets what the last one spoke.
    func reset()
    /// Speaks the sentence in the voice with this identifier; nil is the speaker's own voice.
    func say(_ sentence: String, voice: String?)
    /// Returns when everything said so far has played, or at once after stop().
    func finish() async
    /// Silences the voice now and drops everything queued.
    func stop()
    /// Whether the sentences are heard. A speaker whose sentences are the product as text (the headless service's)
    /// is not, and a voice-off app's reply still goes to it.
    var audible: Bool { get }
}

extension Speaking {
    public var audible: Bool { true }
}

/// The prototype's levels: 1 click to talk, 2 hands-free, 3 interrupt any time.
public enum Level: Int, CaseIterable, Sendable {
    case clickToTalk = 1, handsFree = 2, interrupt = 3
}

/// Where the conversation is. The window shows its TurnState: waiting and hearing both show as listening.
public enum Phase: Sendable, Hashable {
    /// Level 1: at rest. Levels 2 and 3: paused, the microphone off.
    case idle
    /// Levels 2 and 3: the microphone on, no speech yet.
    case waiting
    /// His turn: speech to text is running.
    case hearing
    /// Level 2 in a wake mode: his segment is being written down and checked for a wake. Shown as listening, so a
    /// segment that turns out not to be a turn never shows as thinking.
    case deciding
    case thinking
    case speaking

    public var state: TurnState {
        switch self {
        case .idle: return .idle
        case .waiting, .hearing, .deciding: return .listening
        case .thinking: return .thinking
        case .speaking: return .speaking
        }
    }
}

public enum TurnEvent: Sendable, Hashable {
    /// The window's one button: Talk / Stop at level 1, the pause control at levels 2 and 3.
    case press
    case speechStarted
    case speechEnded
    /// The reply ended, or there was nothing to reply to.
    case turnOver
}

public enum TurnAction: Sendable, Equatable {
    /// Start his turn: speech to text begins.
    case talk
    /// End his turn: the transcript goes to the model.
    case endTurn
    /// Cancel the reply (level 1's Stop).
    case stopReply
    /// Turn the microphone on and wait for speech.
    case watch
    /// Turn the microphone off, after running Stop if a reply is under way.
    case pause
    /// Level 3: he started talking over the reply. Stop it, keep what was spoken, and start his turn from where
    /// his speech began.
    case interrupt
    /// Back to rest at idle (level 1).
    case rest
    /// Back to waiting for speech (levels 2 and 3).
    case listenAgain
    case ignore
}

/// The one table of turn-taking: (phase, event, level) to an action. The levels are presets of it.
/// While the voice plays, and for `tail` after it ends, speech events read the speaking row, so the app never
/// answers itself. Level 3 is level 2 with its thinking and speaking rows changed from ignore to interrupt.
public enum TurnTable {
    typealias Rows = [Phase: [TurnEvent: TurnAction]]

    static let clickToTalk: Rows = [
        .idle: [.press: .talk],
        .hearing: [.press: .endTurn],
        .thinking: [.press: .stopReply, .turnOver: .rest],
        .speaking: [.press: .stopReply, .turnOver: .rest],
    ]

    static let handsFree: Rows = [
        .idle: [.press: .watch],
        .waiting: [.press: .pause, .speechStarted: .talk],
        .hearing: [.press: .pause, .speechEnded: .endTurn],
        .deciding: [.press: .pause],
        .thinking: [.press: .pause, .turnOver: .listenAgain],
        .speaking: [.press: .pause, .turnOver: .listenAgain],
    ]

    static let interrupt: Rows = handsFree.merging([
        .thinking: [.press: .pause, .turnOver: .listenAgain, .speechStarted: .interrupt],
        .speaking: [.press: .pause, .turnOver: .listenAgain, .speechStarted: .interrupt],
    ]) { $1 }

    static func rows(_ level: Level) -> Rows {
        switch level {
        case .clickToTalk: return clickToTalk
        case .handsFree: return handsFree
        case .interrupt: return interrupt
        }
    }

    public static func action(_ phase: Phase, _ event: TurnEvent, level: Level) -> TurnAction {
        rows(level)[phase]?[event] ?? .ignore
    }
}

/// When each moment of a turn happened, for voice-check's timings.
public struct TurnTimes: Sendable {
    public var endOfSpeech: Date
    public var transcript: Date?
    public var firstToken: Date?
    public var firstSentence: Date?
    public var firstAudio: Date?
    /// The last run of the app's tool in this turn: when it started and ended.
    public var toolStart: Date?
    public var toolEnd: Date?
}

/// One call the model asked for in a turn, and what became of it.
public struct ToolCallRecord: Sendable, Equatable {
    public enum Outcome: String, Sendable, Equatable {
        /// The tool ran, and did what it was asked.
        case ran
        /// It reached the loop limit and was answered "limit reached: answer now" without running.
        case limited
        /// The tool answered "held": it changed nothing, and waits for his plain yes.
        case held
        /// The rerun of a held call after his plain yes.
        case confirmed
    }

    /// The name of the app's tool it called.
    public let tool: String
    public let args: [String]
    public var outcome = Outcome.ran
    public var result: CommandResult?
    /// Held: what the tool said it would remove.
    public var line: String?
    /// Held by AppToolTurn in this process: the call as it will be rerun.
    public var held: HeldCall? {
        didSet { line = held?.line ?? line }
    }

    public init(tool: String, args: [String], outcome: Outcome = .ran, line: String? = nil) {
        self.tool = tool
        self.args = args
        self.outcome = outcome
        self.line = line
    }
}

public struct TurnRecord: Sendable {
    public let said: String
    /// What the reply said, or what was spoken of it when stopped (followed by "…").
    public let reply: String?
    public let times: TurnTimes
    public let stopped: Bool
    public let error: String?
    /// Level 3: stopped because he talked over it.
    public var interrupted = false
    /// The app's tool calls in this turn, run or turned away at the limit.
    public var toolCalls: [ToolCallRecord] = []
}

/// The turn's state machine, driven by TurnTable. Level 1: idle, listening, thinking, speaking, idle, with Stop
/// ending his turn while listening and cancelling the reply while thinking or speaking. Level 2: listening, thinking,
/// speaking, listening, with the detector ending his turn and the pause control turning the microphone off.
/// Level 3: level 2, and speech while thinking or speaking stops the reply and starts his turn.
@MainActor
@Observable
public final class Conversation {
    public private(set) var phase: Phase = .idle
    public var state: TurnState { phase.state }
    public private(set) var level: Level = .clickToTalk
    /// The instances a turn runs in: one per running app with a config, and the plain conversation.
    @ObservationIgnored public let instances: AppInstances
    /// The instance of the turn that last chose one: a level 1 turn chooses it once his words are written down.
    public private(set) var current: AppInstance
    /// The current (or last) turn's instance's memory.
    public var memory: Memory { current.memory }
    /// The last change of state was an interruption (the window cuts to listening faster then).
    @ObservationIgnored public private(set) var interrupted = false
    /// Levels 2 and 3: paused, the microphone off.
    public var paused: Bool { level != .clickToTalk && phase == .idle }
    /// Level 2 in a wake mode: the last segment with words was dropped, no turn. The window shows it (V23) until
    /// the next segment's speech starts, the level changes or Voice pauses. Written only here.
    public private(set) var lastTurnDropped = false

    /// The reply of an app whose config turns its voice off (HostApp.speaks false), shown as text instead of spoken
    /// (V27): it grows sentence by sentence, stays `shownFor` seconds after the turn ends, and goes at the next turn.
    public private(set) var shownReply: ShownReply?
    /// How long a shown reply stays after its turn ends (seconds).
    @ObservationIgnored public var shownFor = 8.0

    public struct ShownReply: Equatable, Sendable {
        /// The app's name, which the pill shows above the reply.
        public var app: String
        public var text: String

        public init(app: String, text: String) {
            self.app = app
            self.text = text
        }
    }

    /// The current (or last) turn's instance's model.
    public var model: any LanguageModel { current.model }
    @ObservationIgnored public var systemPrompt: String
    /// The app of the turn that last chose its instance: levels 2 and 3, whose turns run in the plain conversation,
    /// hold none. Nil is the plain conversation, with no tools.
    public var app: HostApp? { current.app }
    /// Runs the app's tool, a normal call (ask) or the rerun of a held one after his yes: the one seam both go
    /// through (tests count the runs through it).
    @ObservationIgnored public var runTool: AppToolTurn.Run = { command, args, folder, confirm in
        await CommandRunner.run(command, args, in: folder, confirm: confirm)
    }
    @ObservationIgnored public var listener: any Listening
    @ObservationIgnored public let speaker: any Speaking
    /// Hands-free listening, for levels 2 and 3.
    @ObservationIgnored public var watcher: (any SpeechWatching)? {
        didSet { watcher?.onSpeech = { [weak self] k in self?.heard(k) } }
    }
    /// Speech events are ignored for this long after the voice's last buffer has played (seconds).
    @ObservationIgnored public var tail = 0.2
    /// Called when a turn ends, however it ended.
    @ObservationIgnored public var onTurnEnd: ((TurnRecord) -> Void)?
    /// Called when a state starts (the app uses it to run the microphone and the audio engine).
    @ObservationIgnored public var onState: ((TurnState) -> Void)?
    /// Level 2's wake choice (the prototype wake mode, AppTurns.wakeMode): when set, each level 2 segment is asked
    /// once its words are written down, and is a turn only if it chooses one; nil is plain level 2.
    @ObservationIgnored public var wake: Choose?
    /// How the last wake choice found its app (AppTurns.Route: name, front or jev), for the wake line; nil: not known.
    @ObservationIgnored public var wakeRoute: () -> String? = { nil }
    /// One line per wake decision, never his words.
    @ObservationIgnored public var log: (String) -> Void = { NSLog("%@", $0) }

    @ObservationIgnored private var turnID = 0
    @ObservationIgnored private var said = ""
    /// What this turn sent the model as his words: what he said, with a held batch's outcome after it. Memory keeps
    /// this, so a kept Claude Code session sees the same earlier messages next turn.
    @ObservationIgnored private var sent = ""
    /// The held batch this turn took out of the table once it had words and a choice: settled by what he says now,
    /// then gone. A turn that ends before that never takes it, so it waits in the table for his next turn with words.
    @ObservationIgnored private var batch: HeldBatch?
    /// The current turn's one choice, asked once with his words; nil runs it in the plain conversation.
    @ObservationIgnored private var choose: Choose?
    @ObservationIgnored private var times: TurnTimes?
    /// When the current segment's speech was detected, for the wake line's segment length.
    @ObservationIgnored private var heardAt: Date?
    /// The voice of the reply being spoken: its place's (AppInstances.voice), asked once per reply.
    @ObservationIgnored private var voice: String?
    /// The fresh-start line the current reply opened with (AppInstance.freshLine): spoken, never remembered.
    @ObservationIgnored private var opener: String?
    /// The current reply is shown, not spoken: its instance's app has its voice off.
    @ObservationIgnored private var quiet = false
    /// The sentences shown so far of a quiet reply, as `speaker.spoken` holds those of a spoken one.
    @ObservationIgnored private var shownSentences: [String] = []
    /// Counts shown replies, so a reply's clearing never clears a later one.
    @ObservationIgnored private var shownID = 0
    @ObservationIgnored private var replyTask: Task<Void, Never>?
    @ObservationIgnored private var tailEnds: Date?
    @ObservationIgnored private var pendingLevel: Level?
    /// A turn interrupted while its speech to text was still finishing: its transcript is kept with no reply.
    @ObservationIgnored private var cutWhileTranscribing: Int?

    /// One model object shared by every instance: for a conversation with no apps (voice-check's hands-free runs, tests).
    public convenience init(model: any LanguageModel, systemPrompt: String, listener: any Listening,
                            speaker: any Speaking, watcher: (any SpeechWatching)? = nil) {
        self.init(instances: AppInstances(makeModel: { _ in model }), systemPrompt: systemPrompt, listener: listener,
                  speaker: speaker, watcher: watcher)
    }

    public init(instances: AppInstances, systemPrompt: String, listener: any Listening, speaker: any Speaking,
                watcher: (any SpeechWatching)? = nil) {
        self.instances = instances
        current = instances.plain
        self.systemPrompt = systemPrompt
        self.listener = listener
        self.speaker = speaker
        self.watcher = watcher
        watcher?.onSpeech = { [weak self] k in self?.heard(k) }
        speaker.onStart = { [weak self] in self?.voiceStarted() }
        instances.onEnd = { [weak self] i in self?.ended(i) }
    }

    /// An instance ended (its app quit, its config changed, the model changed). If it holds the running reply, the
    /// reply stops as Stop stops it; once at rest the conversation lets go of it, so its model (and a Claude Code
    /// process) goes away with it.
    private func ended(_ i: AppInstance) {
        guard i === current else { return }
        stopReply()
        if phase == .idle || phase == .waiting { current = instances.plain }
    }

    /// The listener for this level's turns.
    private var active: any Listening {
        level == .clickToTalk ? listener : (watcher ?? listener)
    }

    /// The window's one button: Talk / Stop at level 1, the pause control at levels 2 and 3.
    public func press() async {
        await run(TurnTable.action(phase, .press, level: level))
    }

    /// What the detector heard. At level 2, while the voice plays and for `tail` after, speech reads the speaking row.
    public func heard(_ kind: SpeechEvent.Kind) {
        var p = phase
        if level == .handsFree, p == .waiting, let t = tailEnds, Date() < t { p = .speaking }
        let a = TurnTable.action(p, kind == .started ? .speechStarted : .speechEnded, level: level)
        Task { await run(a) }
    }

    /// Changes level now if idle or waiting for speech, else once the turn is over. Levels 2 and 3 need a watcher.
    public func setLevel(_ l: Level) {
        pendingLevel = l
        applyPendingLevel()
    }

    private func applyPendingLevel() {
        guard let l = pendingLevel, phase == .idle || phase == .waiting else { return }
        pendingLevel = nil
        guard l != level, l == .clickToTalk || watcher != nil else { return }
        lastTurnDropped = false
        if phase == .waiting {
            watcher?.stopWatching()
            level = l
            guard l != .clickToTalk, let watcher else { set(.idle); return }
            // Between levels 2 and 3 it keeps listening, with the microphone restarted for the new level.
            do {
                try watcher.startWatching(duringReplies: l == .interrupt)
                tailEnds = nil
            } catch {
                set(.idle)
                onTurnEnd?(TurnRecord(said: "", reply: nil, times: TurnTimes(endOfSpeech: Date()), stopped: false, error: "listening: \(error.localizedDescription)"))
            }
            return
        }
        level = l
    }

    private func run(_ a: TurnAction) async {
        switch a {
        case .talk: await beginTurn(choosing: level == .handsFree ? wake : nil)
        case .endTurn: await endTurn()
        case .stopReply: stopReply()
        case .watch: watch()
        case .pause: pause()
        case .interrupt: await interrupt()
        case .rest, .listenAgain, .ignore: break
        }
    }

    /// Levels 2 and 3: microphone on, waiting for speech.
    private func watch() {
        guard phase == .idle, let watcher else { return }
        do {
            try watcher.startWatching(duringReplies: level == .interrupt)
            tailEnds = nil
            set(.waiting)
        } catch {
            onTurnEnd?(TurnRecord(said: "", reply: nil, times: TurnTimes(endOfSpeech: Date()), stopped: false, error: "listening: \(error.localizedDescription)"))
        }
    }

    /// Levels 2 and 3: the pause control. While thinking or speaking it first runs Stop. A sentence it cuts while
    /// heard or decided had no words yet, so a held batch stays waiting for his next turn with words.
    private func pause() {
        switch phase {
        case .thinking, .speaking: stopReply(pausing: true)
        case .hearing, .deciding:
            turnID += 1
            watcher?.cancel()
        default: break
        }
        watcher?.stopWatching()
        tailEnds = nil
        lastTurnDropped = false
        set(.idle)
        applyPendingLevel()
    }

    /// Switching models forgets the conversation: every instance starts again fresh on the one model, and each that
    /// held anything says so at its next reply.
    public func setModel(_ model: any LanguageModel) {
        instances.restart(makeModel: { _ in model })
    }

    /// What a turn does with his words: run in an instance, only say a line ("Brindle isn't open."), or, in a wake
    /// mode at level 2, be dropped: no turn at all.
    public enum TurnChoice {
        case instance(AppInstance)
        case say(String)
        case drop
    }

    /// Async, so a wake check that needs to wait (a network call) plugs into the same step.
    public typealias Choose = @MainActor (String) async -> TurnChoice

    /// Level 1's Talk. Listening and speech to text are the same for every app, so the turn takes its instance
    /// only once his words are written down: `choose` is asked then, once (AppTurns: a named app, else the active
    /// one). The turn keeps that instance, and its memory is that app's alone.
    public func talk(choosing choose: @escaping Choose) async {
        guard level == .clickToTalk, phase == .idle else { return }
        await beginTurn(choosing: choose)
    }

    /// Level 1's Talk, handed an app with no bundle identifier (nil: the plain conversation): its own instance.
    public func talk(attaching app: HostApp? = nil) async {
        let instance = instances.instance(handed: app)
        await talk { _ in .instance(instance) }
    }

    /// One turn, one instance. Nothing clears an instance's memory but its end or a model change. Levels 2 and 3
    /// run every turn in the plain conversation (no choice), except level 2 in a wake mode, which asks `wake`.
    private func beginTurn(choosing choose: Choose?) async {
        guard phase == (level == .clickToTalk ? .idle : .waiting) else { return }
        self.choose = choose
        if choose == nil { current = instances.plain }
        lastTurnDropped = false
        shownReply = nil
        let id = turnID
        heardAt = Date()
        set(.hearing)
        let l = active
        do {
            try await l.begin()
        } catch {
            guard id == turnID else { return }
            l.cancel()
            finish(TurnRecord(said: "", reply: nil, times: TurnTimes(endOfSpeech: Date()), stopped: false, error: "listening: \(error.localizedDescription)"))
        }
    }

    /// Ends his turn: the transcript goes to the model. An empty transcript returns to idle silently.
    /// Level 2 in a wake mode stays shown as listening (deciding) until the wake choice makes the segment a turn.
    public func endTurn() async {
        guard phase == .hearing else { return }
        let id = turnID
        var t = TurnTimes(endOfSpeech: Date())
        let waking = level == .handsFree && choose != nil && wake != nil
        let before: Phase = waking ? .deciding : .thinking
        set(before)
        let text: String
        do {
            text = try await active.end().trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            guard id == turnID else { return }
            finish(TurnRecord(said: "", reply: nil, times: t, stopped: false, error: "speech to text: \(error.localizedDescription)"))
            return
        }
        if cutWhileTranscribing == id {
            cutWhileTranscribing = nil
            if !text.isEmpty { current.memory.add(.init(said: text, reply: nil)) }
            return
        }
        guard id == turnID, phase == before else { return }
        t.transcript = Date()
        guard !text.isEmpty else {
            if waking { drop(t, said: nil) } else { finish(TurnRecord(said: "", reply: nil, times: t, stopped: false, error: nil)) }
            return
        }
        let chosen = choose
        choose = nil
        let choice = await chosen?(text) ?? .instance(instances.plain)
        guard id == turnID, phase == before else { return }
        if waking { logWake(choice, t) }
        // A turn with words settles the held batch: taken out here, never at the turn's start, so a turn cut or
        // dropped before this point leaves it waiting.
        if case .drop = choice {} else { batch = instances.takeHeld() }
        switch choice {
        case .instance(let instance):
            set(.thinking)
            current = instance
            startReply(text, times: t)
        case .say(let line):
            set(.thinking)
            say(line, heard: text, times: t)
        case .drop:
            drop(t, said: text)
        }
    }

    /// A segment that is no turn: nothing is shown, remembered or asked, and listening goes on at once (no tail).
    /// The held batch stays waiting, as only a turn with words settles it. The detector is rearmed, so
    /// speech he began while it decided is heard afresh. `said` is nil for an empty transcript (no wake line then:
    /// only a segment with words was decided on).
    private func drop(_ t: TurnTimes, said: String?) {
        if said == nil { log("Voice: wake dropped \(segmentLine(t)) (no words)") } else { lastTurnDropped = true }
        turnID += 1
        choose = nil
        times = nil
        heardAt = nil
        tailEnds = nil
        set(.waiting)
        watcher?.rearm()
        applyPendingLevel()
    }

    /// One line per wake decision: what it decided (for a turn, its instance and how it was found: "named
    /// com.example.brindle via jev"), the segment's length (from the detected start of speech to the
    /// detected end) and the decision's time after the end of speech. Never his words.
    private func logWake(_ choice: TurnChoice, _ t: TurnTimes) {
        let what: String
        switch choice {
        case .instance(let i): what = "named \(i.id ?? "plain")" + (wakeRoute().map { " via \($0)" } ?? "")
        case .say: what = "not open"
        case .drop: what = "dropped"
        }
        log("Voice: wake \(what) \(segmentLine(t))")
    }

    private func segmentLine(_ t: TurnTimes) -> String {
        let length = heardAt.map { t.endOfSpeech.timeIntervalSince($0) } ?? 0
        let decided = Date().timeIntervalSince(t.endOfSpeech)
        return String(format: "%.1fs decided %.2fs", length, decided)
    }

    /// A turn that only says a line: no model is asked and no memory keeps it. Stop silences it as it does a reply.
    private func say(_ line: String, heard text: String, times t: TurnTimes) {
        times = t
        speaker.reset()
        // Voice Layer's own line, in no app's instance: the plain conversation's voice.
        voice = instances.voice(nil)
        let id = turnID
        replyTask = Task { [weak self] in
            guard let self else { return }
            var spoken: [String] = []
            self.queue(line, into: &spoken)
            await self.speaker.finish()
            guard self.turnID == id else { return }
            self.finish(TurnRecord(said: text, reply: line, times: self.times ?? t, stopped: false, error: nil))
        }
    }

    /// Stop while thinking or speaking: cancel the stream, silence the voice, keep what was spoken.
    public func stopReply() { stopReply(pausing: false) }

    private func stopReply(pausing: Bool) {
        guard phase == .thinking || phase == .speaking else { return }
        finish(cutReply(), next: pausing ? .rest : nil)
    }

    /// Level 1's Stop: cancel the stream, silence the voice, and remember what was spoken followed by "…".
    private func cutReply() -> TurnRecord {
        replyTask?.cancel()
        replyTask = nil
        speaker.stop()
        var spoken = quiet ? shownSentences : speaker.spoken
        if let opener, spoken.first == opener { spoken.removeFirst() }
        let reply = spoken.isEmpty ? nil : spoken.joined(separator: " ") + " …"
        if !said.isEmpty { current.memory.add(.init(said: sent.isEmpty ? said : sent, reply: reply)) }
        return TurnRecord(said: said, reply: reply, times: times ?? TurnTimes(endOfSpeech: Date()), stopped: true, error: nil)
    }

    /// Level 3: he talked over the reply. Stop runs as at level 1, then his turn starts at once from the detector's
    /// start of speech (the pre-roll), so his first words are kept. Interrupted while thinking, his earlier turn is
    /// remembered with no reply.
    private func interrupt() async {
        guard phase == .thinking || phase == .speaking else { return }
        if said.isEmpty { cutWhileTranscribing = turnID }
        var record = cutReply()
        record.interrupted = true
        finish(record, next: .interrupt)
        await beginTurn(choosing: nil)
    }

    /// Waits until the current turn is over.
    public func waitUntilIdle() async {
        while state != .idle {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Levels 2 and 3: waits until it is listening for his next turn (or paused).
    public func waitUntilWaiting() async {
        while phase != .waiting && phase != .idle {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// What the model is told when his turn after a held batch was not a plain yes.
    public static let notRun = "Not run: he did not give a plain yes to the held commands."
    /// What leads the outputs of the held commands rerun after his plain yes.
    public static let ranAfterYes = "Ran after his yes:"

    /// His turn goes to the model. With an app attached the model may ask to run its tool, and the call runs at
    /// once, unless the tool answers that it is held: then it joins the instance's held batch, which his next turn
    /// with words settles. A plain yes in the same app reruns every held call once, in order, before the model is
    /// asked; anything else in that app runs none and says so; a turn with words anywhere else drops the batch unsaid.
    /// Each run's output goes back to the model, which then answers in words; tool messages live only inside
    /// the turn, and memory keeps what he said (with the batch's outcome) and what was spoken.
    private func startReply(_ text: String, times t: TurnTimes) {
        said = text
        sent = text
        times = t
        speaker.reset()
        let id = turnID
        let instance = current
        voice = instances.voice(instance.id)
        quiet = speaker.audible && !(instance.app?.speaks ?? true)
        shownReply = nil
        shownSentences = []
        // An instance Voice emptied says why first, while the model thinks; only the reply's own sentences are kept.
        opener = instance.freshLine
        if let opener { utter(opener) }
        let model = instance.model
        let app = instance.app
        let system = app?.systemPrompt(systemPrompt) ?? systemPrompt
        let pending = batch.flatMap { $0.instance === instance && !instance.ended ? $0 : nil }
        batch = nil
        // The turn's call rules, shared with the tool server Claude Code talks to.
        let rules = app.map { AppToolTurn($0) { [weak self] command, args, folder, confirm in
            await self?.run(command, args, folder, confirm) ?? CommandResult(status: nil, failure: "the conversation is gone")
        } }
        replyTask = Task { [weak self] in
            var sentences: [String] = []
            var calls: [ToolCallRecord] = []
            var failure: String?
            var newest = text
            if let pending, let rules {
                if Consent.isPlainYes(text) {
                    var outputs = [Self.ranAfterYes]
                    for held in pending.calls {
                        let (output, record) = await rules.confirm(held)
                        calls.append(record)
                        outputs.append(output)
                    }
                    newest = text + "\n\n" + outputs.joined(separator: "\n\n")
                } else {
                    newest = text + "\n\n" + Self.notRun
                }
                // Stopped while the batch ran: no stream was started, so there is nothing to cancel.
                guard self?.turnID == id else { return }
            }
            guard let self else { return }
            self.sent = newest
            var messages = instance.memory.messages(system: system, newTurn: newest)
            var toolsOn = app != nil
            passes: while true {
                var splitter = SentenceSplitter()
                var words = ""
                var asked: [ToolCall] = []
                do {
                    for try await event in model.reply(to: messages, tools: toolsOn ? app.map { [$0.tool] } ?? [] : []) {
                        guard self.turnID == id else { return }
                        if case .toolRecords = event {} else if self.times?.firstToken == nil { self.times?.firstToken = Date() }
                        switch event {
                        case .text(let piece):
                            words += piece
                            for s in splitter.append(piece) { self.queue(s, into: &sentences) }
                        case .toolCall(let c):
                            asked.append(c)
                        case .toolRecords(let records):
                            // Claude's calls, answered by voice-tools: its held ones join the batch, checked
                            // against this app.
                            for r in records {
                                calls.append(r)
                                if let held = rules?.held(from: r) { self.instances.hold(held, in: instance) }
                            }
                        }
                    }
                    guard self.turnID == id else { return }
                    for s in splitter.finish() { self.queue(s, into: &sentences) }
                } catch {
                    if error is CancellationError || Task.isCancelled { return }
                    failure = error.localizedDescription
                    break passes
                }
                // Only the first call is acted on; the model can ask for another in its next pass.
                guard toolsOn, let rules, let call = asked.first else { break }
                messages.append(.calls([call], said: words))
                let (answer, record) = await rules.answer(call)
                // Held even if the turn was stopped meanwhile: the tool held it, and his next turn settles it.
                if let held = record?.held { self.instances.hold(held, in: instance) }
                guard self.turnID == id else { return }
                if let record {
                    calls.append(record)
                    if record.outcome == .limited { toolsOn = false }
                }
                messages.append(.result(of: call, answer))
            }
            guard self.turnID == id else { return }
            if failure != nil, sentences.isEmpty {
                self.utter("Sorry, I couldn't reach the model.")
            }
            if !self.quiet { await self.speaker.finish() }
            guard self.turnID == id else { return }
            let reply = sentences.isEmpty ? nil : sentences.joined(separator: " ")
            instance.memory.add(.init(said: newest, reply: reply))
            var record = TurnRecord(said: text, reply: reply, times: self.times ?? t, stopped: false, error: failure)
            record.toolCalls = calls
            self.finish(record)
        }
    }

    /// Runs the app's tool, noting when.
    private func run(_ command: String, _ args: [String], _ folder: URL, _ confirm: Confirm) async -> CommandResult {
        times?.toolStart = Date()
        let r = await runTool(command, args, folder, confirm)
        times?.toolEnd = Date()
        return r
    }

    private func queue(_ sentence: String, into sentences: inout [String]) {
        if times?.firstSentence == nil { times?.firstSentence = Date() }
        sentences.append(sentence)
        utter(sentence)
    }

    /// One sentence of the reply: spoken, or shown when the app has its voice off. The first shown sentence counts
    /// as the voice starting, so the turn moves to speaking just as a spoken one does.
    private func utter(_ sentence: String) {
        guard quiet else { return speaker.say(sentence, voice: voice) }
        shownSentences.append(sentence)
        if let shown = shownReply {
            shownReply?.text = shown.text + " " + sentence
        } else {
            shownID += 1
            shownReply = ShownReply(app: current.app?.name ?? "", text: sentence)
        }
        voiceStarted()
    }

    private func voiceStarted() {
        guard phase == .thinking else { return }
        if times?.firstAudio == nil { times?.firstAudio = Date() }
        set(.speaking)
    }

    /// The turn is over: rest at idle (level 1), or wait for his next turn (levels 2 and 3) with speech ignored
    /// for `tail`, then the detector rearmed, so its own voice never starts a turn.
    /// Level 3 needs no tail: its speaking row listens to him, and the Mac's echo cancellation removes its own voice.
    /// After an interruption it waits for nothing: his turn starts at once.
    private func finish(_ record: TurnRecord, next override: TurnAction? = nil) {
        turnID += 1
        if current.ended { current = instances.plain }
        said = ""
        sent = ""
        opener = nil
        batch = nil
        choose = nil
        times = nil
        heardAt = nil
        replyTask = nil
        if quiet, shownReply != nil {
            let id = shownID, wait = shownFor
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                guard let self, self.shownID == id else { return }
                self.shownReply = nil
            }
        }
        quiet = false
        shownSentences = []
        let next = override ?? TurnTable.action(.speaking, .turnOver, level: level)
        if next == .interrupt || (next == .listenAgain && level == .interrupt) {
            tailEnds = nil
            set(.waiting, interrupted: next == .interrupt)
        } else if next == .listenAgain {
            let ends = Date().addingTimeInterval(tail)
            tailEnds = ends
            set(.waiting)
            let tail = self.tail
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(tail))
                guard let self, self.tailEnds == ends, self.phase == .waiting else { return }
                self.watcher?.rearm()
            }
        } else {
            set(.idle)
        }
        onTurnEnd?(record)
        applyPendingLevel()
    }

    private func set(_ p: Phase, interrupted: Bool = false) {
        guard p != phase else { return }
        let old = phase.state
        phase = p
        if p.state != old {
            self.interrupted = interrupted
            onState?(p.state)
        }
    }
}

/// His plain yes to a held batch: the whole of what he said, lowercased with punctuation dropped, is made only of
/// agreeing words (yes, yeah, yep, sure, okay, ok, please, go ahead, do it), repeated or combined as he likes.
/// Anything else is not a yes: "do not delete them", "okay, no, keep the gym", "sure, except the dentist".
/// This replaced the earlier first-word rule, which read "do not…" as a yes.
/// Custom because a fixed word list is exact, instant and testable, where asking the model would let the model
/// decide; ConfirmBatchTests freezes it.
public enum Consent {
    static let words: Set<String> = ["yes", "yeah", "yep", "sure", "okay", "ok", "please"]
    static let pairs: [[String]] = [["go", "ahead"], ["do", "it"]]

    public static func isPlainYes(_ said: String) -> Bool {
        let kept = said.lowercased().unicodeScalars.filter {
            !CharacterSet.punctuationCharacters.contains($0) && !CharacterSet.symbols.contains($0)
        }
        let w = String(String.UnicodeScalarView(kept)).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !w.isEmpty else { return false }
        var i = 0
        while i < w.count {
            if words.contains(w[i]) { i += 1; continue }
            if i + 1 < w.count, pairs.contains([w[i], w[i + 1]]) { i += 2; continue }
            return false
        }
        return true
    }
}
