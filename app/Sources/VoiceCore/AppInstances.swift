import Foundation
import Observation

// What this is for: one conversation per app. Each running app with a Voice Layer config has its own instance (its
// own memory and its own model object) that starts fresh when the app launches and ends when it quits, so talking
// to a second app never wipes what was said to the first. An instance Voice itself empties (a model change, or the
// app's config changing) says so aloud: its next reply opens with its reason's `freshLine`. The hotkey, microphone, voice and model choice stay one,
// shared: only one turn runs at a time, and an instance not in front waits with its conversation intact.
// Custom because the rule (one per running app with a config, fresh at launch, gone at quit, restarted on a model
// change) is this app's own; the pattern elsewhere is a store of histories keyed by a session id (LangChain's
// per-session chat history), and a dictionary of Memory values needs nothing imported. AppInstancesTests freezes it.

/// The held calls of one instance's turn, waiting for his next turn with words: a plain yes reruns them all,
/// anything else runs none.
@MainActor
public struct HeldBatch {
    public let instance: AppInstance
    public internal(set) var calls: [HeldCall] = []
}

/// Why an instance started or ended, as the log line names it.
public enum InstanceReason: String, Sendable {
    /// Started: an app launched (or a check after one found an app it had missed).
    case launch
    /// Ended: its app is no longer running.
    case quit
    case voiceStart = "voice start"
    /// Started at a turn's start: the app's launch was missed, or its config was added since.
    case firstTurn = "first turn"
    case modelChange = "model change"
    /// Its config file or VOICE.md changed (a new tool, prompt or VOICE.md is a new conversation), or the config is
    /// gone or refused.
    case configChange = "config change"

    /// The one line a conversation's first reply opens with when Voice emptied it for this reason, in an app named
    /// `app` (nil: the plain conversation). Only a model change and a config change have one: an app's launch and
    /// Voice's start are fresh by his own rule, and say nothing.
    public func freshLine(app: String?) -> String? {
        switch self {
        case .modelChange: return "Fresh start: the model changed."
        case .configChange: return app.map { "Fresh start: \($0)'s config changed." }
        case .launch, .quit, .voiceStart, .firstTurn: return nil
        }
    }
}

/// One app's conversation: the app (nil for the plain conversation), the remembered exchanges and the model
/// object, which for Claude Code holds the app's own process. Its working folder is the app's (`HostApp.folder`).
/// A class, so a turn holds the instance it started with for its whole life, even if the instance ends meanwhile.
@MainActor
public final class AppInstance {
    /// The app's bundle identifier, or the key it was handed under; nil for the plain conversation.
    public let id: String?
    public let app: HostApp?
    public let model: any LanguageModel
    /// Written by the conversation's turns.
    public internal(set) var memory = Memory(limit: 6)
    /// Ended: its app quit, its config changed, or the model changed; the instance that replaces it starts fresh,
    /// and says why at its first reply when this one held anything. Nothing runs a new turn in it.
    public internal(set) var ended = false
    /// Why Voice started it fresh in place of an instance that held at least one exchange (a model change or a
    /// config change); nil for none.
    public let fresh: InstanceReason?

    public init(id: String?, app: HostApp?, model: any LanguageModel, fresh: InstanceReason? = nil) {
        self.id = id
        self.app = app
        self.model = model
        self.fresh = fresh
    }

    /// The line its next reply opens with: its fresh start's, while its memory is still empty. Never remembered.
    public var freshLine: String? {
        memory.exchanges.isEmpty ? fresh?.freshLine(app: app?.name) : nil
    }
}

/// The table of instances: one plain conversation always, and exactly one instance per running app whose config
/// the lookup finds, valid while that config is unchanged. One operation keeps it so, `reconcile`, and every
/// trigger calls it: an app's launch or quit, an app coming to the front, Voice's start, a level 1 turn, a model
/// change.
/// Observed: what names the app the next turn talks to (AppTurns.nextTurnApp) follows an instance starting or ending.
@MainActor
@Observable
public final class AppInstances {
    public typealias MakeModel = (HostApp?) -> any LanguageModel

    /// Builds an instance's model for its app (nil: the plain conversation).
    @ObservationIgnored public private(set) var makeModel: MakeModel
    /// An app's config, looked up afresh by bundle identifier (HostApp.lookup in the app).
    @ObservationIgnored public var lookup: (String) -> HostApp.Lookup = { _ in .none }
    /// The bundle identifiers of the running apps (NSWorkspace in the app).
    @ObservationIgnored public var running: () -> Set<String> = { [] }
    /// One line per instance started or ended.
    @ObservationIgnored public var log: (String) -> Void = { NSLog("%@", $0) }
    /// A place's voice, by its app's bundle identifier (nil: the plain conversation): PlaceVoices.voice in the app.
    /// Nil speaks in the speaker's own voice.
    @ObservationIgnored public var voice: (String?) -> String? = { _ in nil }
    /// Loads a voice ahead of its place's first reply, so that reply starts as fast as any other.
    @ObservationIgnored public var loadVoice: (String) -> Void = { _ in }
    /// Called after an instance ends (the conversation stops a reply running in it).
    @ObservationIgnored public var onEnd: ((AppInstance) -> Void)?

    public private(set) var plain: AppInstance
    public private(set) var apps: [String: AppInstance] = [:]
    /// The one held batch, of the instance whose turn held it: one per Voice Layer, since one turn runs at a time.
    /// His next turn with words takes it out (`takeHeld`), so it never outlives that turn; a turn cut or dropped before
    /// it has words leaves it waiting, and an instance's end drops it.
    @ObservationIgnored public internal(set) var held: HeldBatch?

    /// Takes the held batch out, leaving none.
    public func takeHeld() -> HeldBatch? {
        defer { held = nil }
        return held
    }

    /// Adds a held call to `instance`'s batch, once: a call with the same tool and arguments is already in it.
    public func hold(_ call: HeldCall, in instance: AppInstance) {
        var batch = held?.instance === instance ? held! : HeldBatch(instance: instance)
        if !batch.calls.contains(where: { $0.isSame(as: call) }) { batch.calls.append(call) }
        held = batch
    }

    public init(makeModel: @escaping MakeModel) {
        self.makeModel = makeModel
        plain = AppInstance(id: nil, app: nil, model: makeModel(nil))
    }

    /// Makes the table hold exactly one instance per running app with a config: starts the missing ones (with
    /// `reason`), ends those whose app is gone (quit) and those whose config changed, is gone or is refused
    /// (config change, a changed one starting again fresh), and leaves the rest. Voice itself never gets one.
    /// Returns what each running app's lookup found.
    @discardableResult
    public func reconcile(running ids: Set<String>, reason: InstanceReason) -> [String: HostApp.Lookup] {
        reconcile(running: ids, reason: reason, held: [])
    }

    /// The same; `held` names the apps whose instances, ended just before (a model change), held an exchange: those
    /// start again with `reason` as their fresh start. A changed config's instance gives its own.
    @discardableResult
    private func reconcile(running ids: Set<String>, reason: InstanceReason, held: Set<String>) -> [String: HostApp.Lookup] {
        var found: [String: HostApp.Lookup] = [:]
        for id in ids.sorted() where !id.isEmpty && id.caseInsensitiveCompare(HostApp.ownBundleID) != .orderedSame {
            let f = lookup(id)
            found[id] = f
            let existing = apps[id]
            if let existing, existing.app == f.app { continue }
            if let existing { end(existing, .configChange) }
            guard let app = f.app else { continue }
            let why = existing == nil ? reason : .configChange
            let heldAny = existing.map { !$0.memory.exchanges.isEmpty } ?? held.contains(id)
            start(id, app, why, fresh: heldAny ? why : nil)
        }
        for (id, i) in apps.sorted(by: { $0.key < $1.key }) where found[id] == nil { end(i, .quit) }
        return found
    }

    /// An app launched: check the rule against the running apps, that one included. (A quit's check is
    /// `reconcile(running:reason: .quit)` with the running apps less the process that quit.)
    public func launched(_ id: String) { reconcile(running: running().union([id]), reason: .launch) }

    /// A level 1 turn's app: checks the rule with the active app counted as running, and gives that app's
    /// instance (the plain one when it has no config, a refused one, or is Voice itself) and what its lookup found.
    public func turn(active id: String?) -> (AppInstance, HostApp.Lookup) {
        let found = reconcile(running: running().union(id.map { [$0] } ?? []), reason: .firstTurn)
        guard let id else { return (plain, .none) }
        return (apps[id] ?? plain, found[id] ?? .none)
    }

    /// An app handed to a turn with no bundle identifier (tests): its own instance, kept while it is handed the same
    /// app, and never touched by `reconcile`'s running apps, as it has no identifier among them.
    public func instance(handed app: HostApp?) -> AppInstance {
        guard let app else { return plain }
        let key = "handed:" + (app.file?.path ?? app.name)
        if let i = handedApps[key], i.app == app { return i }
        let i = AppInstance(id: key, app: app, model: makeModel(app))
        makeFolder(app)
        handedApps[key] = i
        return i
    }

    @ObservationIgnored private var handedApps: [String: AppInstance] = [:]

    /// A model change: every instance ends, the plain one included, and each starts again fresh on `makeModel`;
    /// each that held an exchange opens its next reply with the model change's line.
    public func restart(makeModel: @escaping MakeModel) {
        self.makeModel = makeModel
        let old = plain
        plain = AppInstance(id: nil, app: nil, model: makeModel(nil),
                            fresh: old.memory.exchanges.isEmpty ? nil : .modelChange)
        held = nil
        old.ended = true
        onEnd?(old)
        for (_, i) in handedApps { i.ended = true; onEnd?(i) }
        handedApps = [:]
        let heldAny = Set(apps.filter { !$0.value.memory.exchanges.isEmpty }.keys)
        for (_, i) in apps.sorted(by: { $0.key < $1.key }) { end(i, .modelChange) }
        reconcile(running: running(), reason: .modelChange, held: heldAny)
    }

    private func start(_ id: String, _ app: HostApp, _ reason: InstanceReason, fresh: InstanceReason? = nil) {
        makeFolder(app)
        apps[id] = AppInstance(id: id, app: app, model: makeModel(app), fresh: fresh)
        log("Voice: instance started \(id) (\(reason.rawValue))")
        if let v = voice(id) { loadVoice(v) }
    }

    private func end(_ i: AppInstance, _ reason: InstanceReason) {
        guard let id = i.id, apps[id] === i else { return }
        apps[id] = nil
        i.ended = true
        if held?.instance === i { held = nil }
        log("Voice: instance ended \(id) (\(reason.rawValue))")
        onEnd?(i)
    }

    /// The app's working folder, made if missing and never deleted. A failure is logged; the turn still runs, and
    /// the command's start then fails visibly through CommandResult's failure.
    private func makeFolder(_ app: HostApp) {
        do {
            try FileManager.default.createDirectory(at: app.folder, withIntermediateDirectories: true)
        } catch {
            log("Voice: cannot make \(app.folder.path): \(error.localizedDescription)")
        }
    }
}
