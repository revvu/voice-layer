import Foundation
import Testing
@testable import VoiceCore

/// The active app: one value, two writers (an app coming to the front, a turn opening with an app's name), and
/// the latest wins. A turn picks its instance once, after his words are written down.
@MainActor
@Suite struct ActiveAppTests {
    static let clock = HostApp(name: "Clock", tools: [.init(name: "date", command: "/bin/date", about: "date +%A prints only the weekday.")],
                               folder: URL(fileURLWithPath: "/tmp"))
    static let calendar = HostApp(name: "Calendar", tools: [.init(name: "cal", command: "/usr/bin/cal", about: "cal prints this month's calendar.")],
                                  folder: URL(fileURLWithPath: "/tmp"))

    @MainActor final class Rig {
        var running: Set<String> = ["clock", "calendar", "finder"]
        var files: [String: HostApp] = ["clock": ActiveAppTests.clock, "calendar": ActiveAppTests.calendar]
        var lines: [String] = []
        let listener = FakeListener("")
        let speaker = FakeSpeaker()
        let watcher = FakeWatcher("")
        let instances: AppInstances
        let conversation: Conversation
        let turns: AppTurns

        init() {
            instances = AppInstances { _ in ScriptedModel([]) }
            conversation = Conversation(instances: instances, systemPrompt: "S", listener: listener, speaker: speaker, watcher: watcher)
            conversation.tail = 0.05
            turns = AppTurns(conversation: conversation)
            instances.lookup = { [unowned self] id in files[id].map { .app($0) } ?? .none }
            instances.running = { [unowned self] in running }
            instances.log = { _ in }
            turns.configs = { [unowned self] in files.sorted { $0.key < $1.key }.map { .init(id: $0.key, name: $0.value.name) } }
            turns.log = { [unowned self] in lines.append($0) }
            instances.reconcile(running: running, reason: .voiceStart)
        }

        func model(_ id: String?) -> ScriptedModel {
            (id.flatMap { instances.apps[$0] } ?? instances.plain).model as! ScriptedModel
        }

        /// The words of the newest request an instance's model was sent, without the system prompt.
        func said(_ id: String?) -> [String] { (model(id).requests.last ?? []).dropFirst().map(\.content) }

        /// One tap-tap turn: he says `text`, the reply plays, it rests.
        func talk(_ text: String) async {
            listener.transcript = text
            await turns.hotkey()
            await turns.hotkey()
            await conversation.waitUntilIdle()
        }

        /// The lines that say the active app changed.
        var changes: [String] { lines.filter { $0.hasSuffix(")") } }
    }

    @Test func theLatestOfNamingOrComingToTheFrontWins() async {
        let r = Rig()
        var seen: [String?] = []
        r.turns.activated("clock")
        seen.append(r.turns.activeApp)
        await r.talk("Calendar, show me this month.")
        seen.append(r.turns.activeApp)
        await r.talk("What day is it today?")
        seen.append(r.turns.activeApp)
        r.turns.activated("finder")
        seen.append(r.turns.activeApp)
        await r.talk("Clock, what day is it?")
        seen.append(r.turns.activeApp)
        #expect(seen == ["clock", "calendar", "calendar", "finder", "clock"])
        #expect(r.changes == ["Voice: active app clock (front)", "Voice: active app calendar (name)",
                              "Voice: active app finder (front)", "Voice: active app clock (name)"])
    }

    @Test func theAppInFrontAtStartIsLoggedAsStart() {
        let r = Rig()
        r.turns.activated("clock", .start)
        #expect(r.turns.activeApp == "clock")
        #expect(r.lines == ["Voice: active app clock (start)"])
    }

    @Test func aNamedTurnRunsInThatAppsInstanceWithHisWordsUnchanged() async {
        let r = Rig()
        r.turns.activated("clock")
        await r.talk("My cat is called Pip.")
        #expect(r.turns.route == .active)
        await r.talk("Calendar, show me this month.")
        #expect(r.turns.route == .name)
        // The named app's own prompt and memory, and his words as he said them, name included.
        #expect(r.conversation.app == Self.calendar)
        #expect(r.model("calendar").requests.count == 1)
        #expect(r.model("calendar").requests[0].first?.content.contains("You can run Calendar's command-line tool") == true)
        #expect(r.said("calendar") == ["Calendar, show me this month."])
        #expect(r.instances.apps["calendar"]?.memory.exchanges.map(\.said) == ["Calendar, show me this month."])
        // The app he was talking to before is untouched.
        #expect(r.model("clock").requests.count == 1)
        #expect(r.instances.apps["clock"]?.memory.exchanges.map(\.said) == ["My cat is called Pip."])
        // The next turn with no name stays with the named app.
        await r.talk("And next month?")
        #expect(r.turns.route == .active)
        #expect(r.said("calendar") == ["Calendar, show me this month.", "Done.", "And next month?"])
        // The turn-start line names the active app at the tap.
        #expect(r.lines.filter { !$0.hasSuffix(")") } == ["Voice: active app clock: Clock", "Voice: active app clock: Clock",
                                                         "Voice: active app calendar: Calendar"])
    }

    @Test func aNamedAppThatIsNotOpenIsSaidSoAndNothingElseChanges() async {
        let r = Rig()
        r.turns.activated("clock")
        await r.talk("My cat is called Pip.")
        r.running.remove("calendar")
        r.instances.reconcile(running: r.running, reason: .quit)
        r.speaker.reset()
        var record: TurnRecord?
        r.conversation.onTurnEnd = { record = $0 }
        await r.talk("Calendar, what's today?")
        #expect(r.turns.route == .notOpen)
        #expect(r.speaker.spoken == ["Calendar isn't open."])
        #expect(record?.said == "Calendar, what's today?" && record?.reply == "Calendar isn't open.")
        // No model call, no memory, the active app unchanged, and it rests.
        #expect(r.model("clock").requests.count == 1 && r.model(nil).requests.isEmpty)
        #expect(r.instances.apps["clock"]?.memory.exchanges.count == 1 && r.instances.plain.memory.exchanges.isEmpty)
        #expect(r.instances.apps["calendar"] == nil)
        #expect(r.turns.activeApp == "clock")
        #expect(r.conversation.phase == .idle && r.conversation.state == .idle)
    }

    @Test func theNextTurnsAppIsTheActiveAppsNameAtLevelOne() async {
        let r = Rig()
        #expect(r.turns.nextTurnApp == nil)  // no app known yet
        r.turns.activated("clock")
        #expect(r.turns.nextTurnApp == "Clock")
        r.turns.activated("finder")  // no config: the plain conversation
        #expect(r.turns.nextTurnApp == nil)
        await r.talk("Calendar, show me this month.")
        #expect(r.turns.nextTurnApp == "Calendar")
        // Voice coming to the front itself changes nothing.
        r.turns.activated(HostApp.ownBundleID)
        r.turns.activated(HostApp.ownBundleID.uppercased())
        #expect(r.turns.activeApp == "calendar" && r.turns.nextTurnApp == "Calendar")
        // Its app quitting leaves no name.
        r.running.remove("calendar")
        r.instances.reconcile(running: r.running, reason: .quit)
        #expect(r.turns.nextTurnApp == nil)
    }

    @Test(arguments: [Level.handsFree, .interrupt])
    func levelsTwoAndThreeShowNoAppAndIgnoreNames(_ level: Level) async {
        let r = Rig()
        r.turns.activated("clock")
        r.conversation.setLevel(level)
        #expect(r.turns.nextTurnApp == nil)
        await r.turns.press()
        r.watcher.transcript = "Calendar, show me this month."
        r.watcher.hear(.started)
        await until { r.conversation.phase == .hearing }
        r.watcher.hear(.ended)
        await until { r.model(nil).requests.count == 1 }
        await r.conversation.waitUntilWaiting()
        // Plain conversation: his words, no app, and the active app is still the one in front.
        #expect(r.said(nil) == ["Calendar, show me this month."])
        #expect(r.conversation.app == nil && r.model("calendar").requests.isEmpty)
        #expect(r.turns.activeApp == "clock" && r.turns.route == nil)
    }

    @Test func aConfigAddedSinceTheAppsLaunchIsFoundWhenTheTurnStarts() async {
        let r = Rig()
        r.turns.activated("finder")
        #expect(r.turns.nextTurnApp == nil)
        r.files["finder"] = HostApp(name: "Finder", tools: Self.clock.tools, folder: URL(fileURLWithPath: "/tmp"))
        r.listener.transcript = "Hello."
        await r.turns.hotkey()
        #expect(r.conversation.phase == .hearing && r.turns.nextTurnApp == "Finder")  // the pill names it while he talks
        await r.turns.hotkey()
        await r.conversation.waitUntilIdle()
        #expect(r.conversation.app?.name == "Finder")
    }
}
