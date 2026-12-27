import Foundation

// Dictation (V18, V19): its own key, tap, speak, tap, and his words are typed where the cursor is. It is not a
// conversation turn: no model reads the words and nothing is spoken back.

/// Who holds the one microphone, and whether a request may take it: one recording at a time (V18).
/// What this is for: two takes on one microphone would silently lose one.
/// Why no library: it is one rule over three states this app owns.
/// Frozen by DictationTests and AttachTests.
public enum MicOwner: Equatable, Sendable {
    /// `listen` is an attached app (Attach): from its listen's opening to its close, takes or no takes, and while its
    /// `voice say` line plays.
    case nobody, conversation, dictation, listen

    public enum Request: Equatable, Sendable {
        /// Any conversation entry point: the hotkey, the window's button, the hands-free starts.
        case conversation
        /// The dictation key's first tap.
        case dictation
        /// An attached app's start.
        case listen
    }

    /// The conversation holds it whenever it is not at rest (at levels 2 and 3 waiting for speech is listening);
    /// dictation holds it from its start until its words are out; an attached app holds it while `listen` is true.
    /// One already recording keeps it: a listen opened during a conversation turn waits for that turn to come to
    /// rest, so the turn's own Stop and pause still work.
    public init(conversation: TurnState, dictation: DictationState, listen: Bool = false) {
        self = dictation != .idle ? .dictation : conversation != .idle ? .conversation : listen ? .listen : .nobody
    }

    /// Dictation and an app's take start only while nobody holds the microphone; the conversation's controls work
    /// unless dictation or an attached app holds it (its own Stop and pause must still work while it holds it itself).
    public func allows(_ request: Request) -> Bool {
        switch request {
        case .dictation, .listen: return self == .nobody
        case .conversation: return self != .dictation && self != .listen
        }
    }

    /// Who holds it, as a refusal names them.
    public var holder: String {
        switch self {
        case .nobody: return "nobody"
        case .conversation: return "the conversation"
        case .dictation: return "dictation"
        case .listen: return "an attached app"
        }
    }
}

/// Dictation's three states: at rest, recording (from the first tap), writing (from the second tap until the words
/// are typed or copied).
public enum DictationState: String, Equatable, Sendable, CaseIterable {
    case idle, recording, writing

    public enum Effect: Equatable, Sendable {
        /// Start the take.
        case start
        /// End the take and write its words.
        case finish
        /// The tap does nothing.
        case ignore
    }

    /// What a tap of the dictation key does, as a pure function of this state and who holds the microphone.
    public func tapped(mic: MicOwner) -> (next: DictationState, effect: Effect) {
        switch self {
        case .idle: return mic.allows(.dictation) ? (.recording, .start) : (.idle, .ignore)
        case .recording: return (.writing, .finish)
        case .writing: return (.writing, .ignore)
        }
    }
}

/// The dictation key's controller: the states above over one listening session, then the words handed to `deliver`.
/// The app gives it the conversation's microphone path with the dictation speech-to-text, and a `deliver` that
/// types the words or, without the typing permission, copies them.
@MainActor
@Observable
public final class Dictation {
    public enum Delivery: Equatable, Sendable {
        /// Typed where the cursor is.
        case typed
        /// No typing permission: the words are on the clipboard.
        case copied
    }

    public private(set) var state: DictationState = .idle
    /// The no-permission message is up: from the moment the words are copied, for `noticeSeconds`.
    public private(set) var notice = false

    @ObservationIgnored private let listener: any Listening
    /// The conversation's state, read only.
    @ObservationIgnored public var conversationState: () -> TurnState = { .idle }
    /// Whether an attached app holds the microphone: a listen open or its say playing (Attach.holds), read only.
    @ObservationIgnored public var appHolds: () -> Bool = { false }
    /// The microphone permission, asked as a conversation turn asks it.
    @ObservationIgnored public var mayListen: () async -> Bool = { true }
    @ObservationIgnored public var deliver: (String) -> Delivery = { _ in .typed }
    @ObservationIgnored public var log: (String) -> Void = { NSLog("%@", $0) }
    /// How long the no-permission message stays (V18's default).
    @ObservationIgnored public var noticeSeconds = 3.0
    /// A start is in flight (the permission prompt, or the speech model still loading): taps wait for it.
    @ObservationIgnored private var starting = false
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    public init(listener: any Listening) {
        self.listener = listener
    }

    public var mic: MicOwner { MicOwner(conversation: conversationState(), dictation: state, listen: appHolds()) }

    /// One tap of the dictation key. There is no press-and-hold path.
    public func tap() async {
        guard !starting else { return log("Voice: dictation tap ignored: the take is still starting") }
        let (next, effect) = state.tapped(mic: mic)
        switch effect {
        case .ignore:
            log("Voice: dictation tap ignored: \(state == .writing ? "the words are being written" : "\(mic.holder) holds the microphone")")
        case .start:
            starting = true
            defer { starting = false }
            guard await mayListen() else { return log("Voice: dictation did not start: no microphone permission") }
            // The conversation may have started while the Mac asked.
            guard mic.allows(.dictation) else { return log("Voice: dictation tap ignored: \(mic.holder) holds the microphone") }
            hideNotice()
            state = next
            do {
                try await listener.begin()
            } catch {
                listener.cancel()
                state = .idle
                log("Voice: dictation did not start: \(error.localizedDescription)")
            }
        case .finish:
            state = next
            var said = ""
            do { said = try await listener.end() } catch { log("Voice: dictation was not written down: \(error.localizedDescription)") }
            let text = said.trimmingCharacters(in: .whitespacesAndNewlines)
            // A take too short to hold a word, or one with no words: nothing is typed.
            if !text.isEmpty, deliver(text) == .copied { showNotice() }
            state = .idle
        }
    }

    private func showNotice() {
        notice = true
        noticeTask = Task { [weak self, noticeSeconds] in
            try? await Task.sleep(for: .seconds(noticeSeconds))
            guard !Task.isCancelled else { return }
            self?.notice = false
        }
    }

    private func hideNotice() {
        noticeTask?.cancel()
        noticeTask = nil
        notice = false
    }
}
