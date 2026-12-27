import Foundation
import Observation

/// The rule that hands a turn its app. One value, the active app, has two writers: the Mac saying an app came to
/// the front, and a turn that lands in a running app's conversation, whether its words open with the app's name
/// ("Brindle, plan my day") or Jev picked the app. Whichever happened last wins, with no timer and nothing else remembered. A level 1 turn picks its instance once,
/// after his words are written down, and that one turn runs in it, so its memory is that app's alone. No config file
/// is the plain conversation. A turn never sets the model: the model is the one he picked, in any app or none.
/// Levels 2 and 3 take no app and ignore names, except in the prototype wake mode (UserDefaults wakeMode, off unless
/// set), where each level 2 segment is asked the same rule as a level 1 turn (`choose`): the name check first (a named
/// open app takes the turn and becomes the active app, with no model call), then the gate of the setting (level 1
/// always passes; the name setting always drops; the jev setting asks Jev, TypeSafe's API, whether the segment is
/// said to Voice, and passes at `jevThreshold` or above), then the app Jev names, which becomes the active app (his
/// decision B of Dec 8), else the active app. The hotkey is level 1's Talk button from any app: at level 2 or 3 it first
/// ends what is running and switches to level 1.
/// Custom because the rule is this app's own (experiments/turn/wake.py is the rule his clips scored); AppTurnsTests,
/// ActiveAppTests, WakeNameTests and JevWakeTests freeze it.
@MainActor
@Observable
public final class AppTurns {
    public let conversation: Conversation

    /// Why the active app changed, as the log line names it.
    public enum Reason: String, Sendable {
        /// The Mac said an app came to the front.
        case front
        /// A turn's words opened with the app's name.
        case name
        /// The app in front when Voice started.
        case start
        /// Jev named the app for a hands-free turn.
        case jev
    }

    /// How a turn found its app, for voice-check's lines and the wake line: its name, the active app (the app in
    /// front, or the last one named), an app named but not open, or the app Jev named.
    public enum Route: String, Sendable {
        case name
        case active = "front"
        case notOpen = "not_open"
        case jev
    }

    /// The active app's bundle identifier; nil before any app is known. An app with no config is still the active
    /// app: its turns are the plain conversation.
    public private(set) var activeApp: String?
    /// How the last turn found its app.
    @ObservationIgnored public private(set) var route: Route?

    /// Every config file's app, read afresh for each turn (HostApp.configs in the app).
    @ObservationIgnored public var configs: () -> [AppName.Config] = { [] }
    /// Asked before listening starts (the microphone's permission).
    @ObservationIgnored public var mayListen: () async -> Bool = { true }
    /// Who holds the one microphone (Dictation.mic in the app): the window's button and the hotkey do nothing while
    /// dictation or an attached app holds it.
    @ObservationIgnored public var mic: () -> MicOwner = { .nobody }
    /// One line per turn start (the active app and what its lookup found) and one per change of the active app.
    @ObservationIgnored public var log: (String) -> Void = { NSLog("%@", $0) }
    /// The hotkey changed the level (to level 1): the app saves it, as picking Level 1 does.
    @ObservationIgnored public var onLevel: ((Level) -> Void)?

    /// The prototype wake modes, the UserDefaults key wakeMode's values. Each applies at level 2 only.
    public enum WakeMode: String, Sendable {
        /// A segment that opens with an app's name is a turn for that app; any other is dropped.
        case name
        /// A segment that opens with an app's name is a turn for that app; any other goes to Jev, and is a turn when
        /// Jev says it is said to Voice: for the app Jev names, which becomes the active app, else the active app.
        /// Anything else is dropped.
        case jev
    }

    /// His TypeSafe key, read when the jev setting starts (KeyStore in the app); nil: no key.
    @ObservationIgnored public var jevKey: () -> String? = { KeyStore.read(JevClient.keyAccount) }
    /// How a Jev call is sent: URLSession in the app; tests replay recorded responses.
    @ObservationIgnored public var jevSend: JevClient.Send?
    /// A Jev call slower than this drops its segment.
    @ObservationIgnored public var jevTimeout = JevClient.defaultTimeout
    /// The score Jev's "said to Voice?" answer must reach for a turn, at or above (UserDefaults jevThreshold in the
    /// app). 0.56, his pick on Dec 7: at 0.5 one of his remarks to someone else (x02) woke Voice in every clip run,
    /// scored 0.51 to 0.55, and 0.56 is the lowest line that drops it (experiments/turn/app-wake.md). Jev's "which
    /// app?" answer has no line: an app it names takes the turn, and "none" is the active app.
    @ObservationIgnored public var jevThreshold = 0.56
    /// The Jev client of the running jev setting; nil when its key was missing.
    @ObservationIgnored private var jev: JevClient?
    /// "No TypeSafe key." is said once per start of the jev setting.
    @ObservationIgnored private var saidNoKey = false

    /// The wake mode; nil (the default) is off, and Voice behaves exactly as without it.
    @ObservationIgnored public var wakeMode: WakeMode? {
        didSet {
            switch wakeMode {
            case nil:
                conversation.wake = nil
            case .name:
                conversation.wake = { [weak self] said in await self?.choose(said, gate: .drop) ?? .drop }
            case .jev:
                jev = jevKey().flatMap { $0.isEmpty ? nil : JevClient(token: $0, timeout: jevTimeout, send: jevSend) }
                saidNoKey = false
                if jev == nil { log("Voice: jev has no TypeSafe key (Keychain service Voice, account typesafe)") }
                conversation.wake = { [weak self] said in await self?.choose(said, gate: .jev) ?? .drop }
            }
        }
    }

    public init(conversation: Conversation) {
        self.conversation = conversation
        conversation.wakeRoute = { [weak self] in self?.route?.rawValue }
    }

    /// The name of the app the next turn talks to, from its config file: the active app's instance's at level 1;
    /// nil for the plain conversation and at levels 2 and 3, which talk to no app. The pill, the menu's "Attached
    /// to" row and the window's line all read this one value, so they cannot disagree.
    public var nextTurnApp: String? {
        guard conversation.level == .clickToTalk, let id = activeApp else { return nil }
        return conversation.instances.apps[id]?.app?.name
    }

    /// An app came to the front (or was in front when Voice started): it is the active app. Voice coming to the
    /// front itself changes nothing.
    public func activated(_ id: String?, _ reason: Reason = .front) {
        if let id, id.caseInsensitiveCompare(HostApp.ownBundleID) == .orderedSame { return }
        set(id, reason)
    }

    private func set(_ id: String?, _ reason: Reason) {
        guard id != activeApp || reason == .start else { return }
        activeApp = id
        log("Voice: active app \(id ?? "none") (\(reason.rawValue))")
    }

    /// Whether a conversation control may act now, logging who holds the microphone when it may not.
    public func mayTakeMic(_ what: String) -> Bool {
        let holder = mic()
        let allowed = holder.allows(.conversation)
        if !allowed { log("Voice: \(what) ignored: \(holder.holder) holds the microphone") }
        return allowed
    }

    /// Asks the permission, then checks the microphone again: dictation or an app's take may have started while
    /// the permission was being asked.
    private func mayStartListening() async -> Bool {
        guard await mayListen() else { return false }
        return mayTakeMic("the conversation's start")
    }

    /// The window's one button: Talk / Stop at level 1, the pause control at levels 2 and 3.
    public func press() async {
        guard mayTakeMic("the window's button") else { return }
        if conversation.level == .clickToTalk, conversation.phase == .idle {
            await startTurn()
        } else {
            if conversation.phase == .idle { guard await mayStartListening() else { return } }
            await conversation.press()
        }
    }

    /// The global hotkey: one tap listens, the next sends. At level 2 or 3, in any phase, it ends what is running
    /// as the pause control does, switches to level 1, and starts a level 1 turn.
    public func hotkey() async {
        guard mayTakeMic("the conversation's key") else { return }
        if conversation.level != .clickToTalk {
            if conversation.phase != .idle { await conversation.press() }
            conversation.setLevel(.clickToTalk)
            guard conversation.level == .clickToTalk else { return }
            onLevel?(.clickToTalk)
        }
        await press()
    }

    /// A level 1 turn's start: the active app's config is looked up afresh, so the pill names it while he talks.
    private func startTurn() async {
        let (_, found) = conversation.instances.turn(active: activeApp)
        log(HostApp.logLine(bundleID: activeApp, found))
        guard await mayStartListening() else { return }
        await conversation.talk { said in await self.choose(said, gate: .pass) }
    }

    /// What a turn that names no app must pass: level 1 always passes, the name setting always drops, and the jev
    /// setting asks Jev.
    enum Gate { case pass, drop, jev }

    /// The turn's one choice, once his words are written down, the same rule at level 1 and in both wake settings.
    /// A turn that lands in an app's conversation makes that app the active app. A named app that is running takes the
    /// turn, with no model call; a named app that is not open is said so, and nothing else changes. A turn that names
    /// no app must pass `gate`; then it goes to the app Jev named, if one is open, else to the active app (the plain
    /// conversation when that has no config).
    func choose(_ said: String, gate: Gate) async -> Conversation.TurnChoice {
        let instances = conversation.instances
        route = nil
        switch AppName.resolve(transcript: said, configs: configs(), running: instances.running(), active: activeApp,
                               log: log) {
        case .notOpen(let name):
            route = .notOpen
            return .say("\(name) isn't open.")
        case .named(let id):
            route = .name
            return .instance(take(id, .name))
        case .active:
            break
        }
        switch gate {
        case .pass:
            break
        case .drop:
            return .drop
        case .jev:
            guard let jev else {
                if saidNoKey { return .drop }
                saidNoKey = true
                return .say("No TypeSafe key.")
            }
            _ = instances.turn(active: nil)  // the table checked against the running apps, as a turn's start does
            let apps = instances.apps.compactMap { id, i in i.app.map { JevClient.App(id: id, app: $0) } }
                .sorted { $0.id < $1.id }
            let outcome = await jev.ask(state: said, apps: apps)
            log(JevClient.logLine(outcome))
            guard let answer = outcome.answer, answer.addressed >= jevThreshold else { return .drop }
            if instances.apps[answer.app] != nil {
                route = .jev
                return .instance(take(answer.app, .jev))
            }
        }
        route = .active
        return .instance(instances.turn(active: activeApp).0)
    }

    /// The one place a turn's app becomes the active app: it is set, then the turn gets its instance.
    private func take(_ id: String, _ reason: Reason) -> AppInstance {
        set(id, reason)
        return conversation.instances.turn(active: id).0
    }
}
