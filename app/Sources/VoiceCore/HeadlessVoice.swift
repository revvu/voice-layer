import Foundation

// What this is for: Voice Layer with no microphone and no voice (voice-serve, on the server): a client sends a turn as
// text for a named app, and fetches the reply one sentence at a time as each is ready. The turn runs in the laptop
// app's own Conversation, with that app's instance (its memory, its model, its tool rules): text stands in for
// listening and a sentence keeper for the voice, so no rule of a turn is written twice.
// Custom because the stand-ins, the one-turn slot, the kept sentences and the bound on a silent turn are this
// command's own; the HTTP layer around them is Hummingbird's. Frozen by HeadlessVoiceTests.

/// Text in place of the microphone: a turn's "transcript" is the words the client sent.
@MainActor
public final class TextListening: Listening {
    public var words = ""
    public init() {}
    public func begin() async throws {}
    public func end() async throws -> String { words }
    public func cancel() {}
}

/// In place of the voice: keeps each sentence the conversation would have spoken, for the client to fetch.
@MainActor
public final class SentenceKeeper: Speaking {
    public var onStart: (() -> Void)?
    public private(set) var spoken: [String] = []
    /// Each sentence as it is said.
    public var onSentence: ((String) -> Void)?

    public init() {}
    public var audible: Bool { false }
    public func reset() { spoken = [] }
    public func say(_ sentence: String, voice: String?) {
        if spoken.isEmpty { onStart?() }
        spoken.append(sentence)
        onSentence?(sentence)
    }
    public func finish() async {}
    public func stop() {}
}

/// The headless Voice Layer: one conversation per app whose config file is in the apps folder, one turn at a time,
/// and only the latest turn's sentences kept.
@MainActor
public final class HeadlessVoice {
    /// What a client can be answered when it fetches a sentence: the sentence, or the end of the reply. An unknown
    /// or replaced turn is the end too, with status 404.
    public enum Answer: Equatable, Sendable {
        case sentence(String)
        case end
        case unknown

        public var status: Int { self == .unknown ? 404 : 200 }
        /// The JSON object the client reads.
        public var json: String {
            switch self {
            case .sentence(let s):
                let data = try! JSONSerialization.data(withJSONObject: ["sentence": s], options: [.withoutEscapingSlashes])
                return String(decoding: data, as: UTF8.self)
            case .end, .unknown:
                return #"{"end":true}"#
            }
        }
    }

    public static let busy = "Still answering the last one."
    public static let noWords = "I didn't get any words."
    public static func noFile(_ id: String) -> String { "No Voice Layer file for \(id) on the server." }
    public static func refused(_ id: String, _ reason: String) -> String {
        "The Voice Layer file for \(id) is refused: \(reason)."
    }

    public let instances: AppInstances
    public let conversation: Conversation
    public let appsFolder: URL
    /// A turn with no new sentence for this long ends with the failure line.
    public var bound: Duration
    /// One line per turn sent and ended, never his words.
    public var log: (String) -> Void = { NSLog("%@", $0) }

    private let listener = TextListening()
    private let keeper = SentenceKeeper()

    private final class Turn {
        let id: String
        var sentences: [String] = []
        var ended = false
        var waiters: [CheckedContinuation<Void, Never>] = []
        var lastChange = Date()
        init(id: String) { self.id = id }
    }

    /// The kept turns: the latest, and the one still running while a busy turn answers.
    private var turns: [String: Turn] = [:]
    /// The turn the conversation is running, if any: its sentences arrive through the keeper.
    private var running: Turn?

    public init(appsFolder: URL, systemPrompt: String, bound: Duration = .seconds(60),
                makeModel: @escaping AppInstances.MakeModel) {
        self.appsFolder = appsFolder
        self.bound = bound
        let instances = AppInstances(makeModel: makeModel)
        instances.lookup = { HostApp.lookup(bundleID: $0, in: appsFolder) }
        // Every app whose file loads counts as running: the server has no apps in front, and an app missing from
        // the running set would have its conversation ended by the next turn's check.
        instances.running = { Set(HostApp.configs(in: appsFolder).map(\.id)) }
        self.instances = instances
        conversation = Conversation(instances: instances, systemPrompt: systemPrompt, listener: listener, speaker: keeper)
        instances.log = { [weak self] in self?.log($0) }
        keeper.onSentence = { [weak self] s in self?.add(s) }
        conversation.onTurnEnd = { [weak self] _ in self?.ended() }
    }

    /// Starts the conversations of every app whose file loads, so each app's first turn finds its model ready.
    public func start() {
        instances.reconcile(running: instances.running(), reason: .voiceStart)
    }

    /// Sends a turn for the app with this bundle identifier, and gives its id. Always a turn: a missing or refused
    /// file, a turn sent while one runs, or no words each make a turn whose one sentence says so.
    public func send(app id: String, words raw: String) async -> String {
        let words = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = running, !r.ended {
            log("Voice: turn busy for \(id)")
            return keep(only: [r], line: Self.busy)
        }
        guard !words.isEmpty else {
            log("Voice: turn with no words for \(id)")
            return keep(only: [], line: Self.noWords)
        }
        let found = instances.turn(active: id).1
        log(HostApp.logLine(bundleID: id, found))
        let choice: Conversation.TurnChoice
        switch found {
        case .app:
            guard let instance = instances.apps[id] else { return keep(only: [], line: Self.noFile(id)) }
            choice = .instance(instance)
        case .none:
            choice = .say(Self.noFile(id))
        case .refused(let reason):
            choice = .say(Self.refused(id, reason))
        }
        let turn = Turn(id: Self.newID())
        let dropped = turns.values
        turns = [turn.id: turn]
        dropped.forEach(wake)
        running = turn
        listener.words = words
        watch(turn)
        await conversation.talk { _ in choice }
        await conversation.endTurn()
        return turn.id
    }

    /// Sentence `n` of the turn (from 0), waiting until it exists or the reply has ended.
    public func sentence(turn id: String, _ n: Int) async -> Answer {
        while true {
            guard let turn = turns[id] else { return .unknown }
            if n < turn.sentences.count { return .sentence(turn.sentences[n]) }
            if turn.ended { return .end }
            await withCheckedContinuation { turn.waiters.append($0) }
        }
    }

    /// A turn that only says `line`, answered at once; every kept turn but `keep` is dropped.
    private func keep(only kept: [Turn], line: String) -> String {
        let turn = Turn(id: Self.newID())
        turn.sentences = [line]
        turn.ended = true
        let dropped = turns.values.filter { t in !kept.contains { $0 === t } }
        turns = Dictionary(uniqueKeysWithValues: (kept + [turn]).map { ($0.id, $0) })
        dropped.forEach(wake)
        return turn.id
    }

    private func add(_ sentence: String) {
        guard let turn = running, !turn.ended else { return }
        turn.sentences.append(sentence)
        turn.lastChange = Date()
        wake(turn)
    }

    private func ended() {
        guard let turn = running, !turn.ended else { return }
        turn.ended = true
        running = nil
        log("Voice: turn ended with \(turn.sentences.count) sentences")
        wake(turn)
    }

    private func wake(_ turn: Turn) {
        let w = turn.waiters
        turn.waiters = []
        w.forEach { $0.resume() }
    }

    /// The bound on a silent turn: no new sentence for `bound` ends it with the failure line and frees the slot.
    private func watch(_ turn: Turn) {
        Task { [weak self] in
            while let self, !turn.ended {
                let quiet = Date().timeIntervalSince(turn.lastChange)
                let left = Self.seconds(self.bound) - quiet
                if left <= 0 {
                    turn.sentences.append(ClaudeCode.failedSpoken)
                    turn.ended = true
                    self.log("Voice: turn ended silent after \(Self.seconds(self.bound)) s")
                    self.wake(turn)
                    if self.running === turn {
                        self.running = nil
                        self.conversation.stopReply()
                    }
                    return
                }
                try? await Task.sleep(for: .seconds(min(left, 1)))
            }
        }
    }

    private static func seconds(_ d: Duration) -> Double {
        Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }

    private static func newID() -> String {
        UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(12).description
    }
}
