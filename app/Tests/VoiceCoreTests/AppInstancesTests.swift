import Foundation
import Testing
@testable import VoiceCore

/// One conversation per app: the table of instances, driven through AppTurns as the app drives it, with an injected
/// lookup, running-apps list and model factory, and a recording fake model per instance.
@MainActor
@Suite struct AppInstancesTests {
    static let date = HostApp(name: "date", tools: [.init(name: "date", command: "/bin/date", about: "date prints the date.")], folder: URL(fileURLWithPath: "/tmp"))
    static let cal = HostApp(name: "cal", tools: [.init(name: "cal", command: "/usr/bin/cal", about: "cal prints a calendar.")], folder: URL(fileURLWithPath: "/tmp"))

    @MainActor final class Rig {
        var front: String? { didSet { turns.activated(front) } }
        var running: Set<String> = []
        var files: [String: HostApp.Lookup] = ["a": .app(AppInstancesTests.date), "b": .app(AppInstancesTests.cal),
                                               "broken": .refused("about: missing")]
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
            instances.lookup = { [unowned self] id in files[id] ?? .none }
            instances.running = { [unowned self] in running }
            instances.log = { [unowned self] in lines.append($0) }
            turns.log = { _ in }
        }

        /// One tap-tap turn with `app` in front: he says `text`, the reply ("Reply to: text") plays, it rests.
        @discardableResult
        func turn(in app: String?, _ text: String) async -> ScriptedModel {
            front = app
            listener.transcript = text
            await turns.hotkey()
            // The turn picks its instance once his words are written down: the app in front, named by none here.
            let model = (app.flatMap { instances.apps[$0] } ?? instances.plain).model as! ScriptedModel
            model.passes = [[.text("Reply to: \(text)")]]
            await turns.hotkey()
            await conversation.waitUntilIdle()
            return model
        }

        func instance(_ id: String) -> AppInstance? { instances.apps[id] }
    }

    /// The words of the newest request a model was sent: his and its, oldest first, without the system prompt.
    func said(_ m: ScriptedModel) -> [String] { (m.requests.last ?? []).dropFirst().map(\.content) }

    @Test func aRunningAppWithAConfigGetsOneFreshInstanceAndNoOtherAppDoes() {
        let r = Rig()
        r.instances.reconcile(running: ["a", "finder", "broken", HostApp.ownBundleID], reason: .voiceStart)
        #expect(Array(r.instances.apps.keys) == ["a"])
        #expect(r.instance("a")?.memory.exchanges.isEmpty == true)
        #expect(r.instance("a")?.app == Self.date)
        #expect(r.lines == ["Voice: instance started a (voice start)"])
        // Checking again changes nothing.
        r.instances.reconcile(running: ["a", "finder"], reason: .launch)
        #expect(r.lines.count == 1)
    }

    @Test func turnsInAThenBThenAKeepAsFirstExchangeAndNoneOfBs() async {
        let r = Rig()
        r.running = ["a", "b"]
        r.instances.reconcile(running: r.running, reason: .voiceStart)
        await r.turn(in: "a", "My cat is called Pip.")
        await r.turn(in: "b", "What day is it?")
        let a = await r.turn(in: "a", "What is my cat called?")
        #expect(said(a) == ["My cat is called Pip.", "Reply to: My cat is called Pip.", "What is my cat called?"])
        #expect(r.conversation.memory.exchanges.count == 2)
        #expect(r.instance("b")?.memory.exchanges.map(\.said) == ["What day is it?"])
        // Each app's turns go to its own model object; nothing was started again.
        #expect(r.lines == ["Voice: instance started a (voice start)", "Voice: instance started b (voice start)"])
    }

    /// The same sequence written against the conversation alone, handed each app as on main before this change,
    /// where it fails: an app switch cleared the memory.
    @Test func turnsInAThenBThenAHandedToTheConversationKeepAsFirstExchange() async {
        let model = ScriptedModel([[.text("Pip is a fine name.")], [.text("It is Wednesday.")], [.text("Your cat is Pip.")]])
        let listener = FakeListener("")
        let c = Conversation(model: model, systemPrompt: "S", listener: listener, speaker: FakeSpeaker())
        for (app, text) in [(Self.date, "My cat is called Pip."), (Self.cal, "What day is it?"), (Self.date, "What is my cat called?")] {
            listener.transcript = text
            await c.talk(attaching: app)
            await c.press()
            await c.waitUntilIdle()
        }
        let third = model.requests[2].map(\.content)
        #expect(third.contains("My cat is called Pip."))
        #expect(!third.contains("What day is it?"))
    }

    @Test func anAppThatQuitsAndLaunchesAgainStartsFresh() async {
        let r = Rig()
        r.running = ["a"]
        r.instances.launched("a")
        await r.turn(in: "a", "My cat is called Pip.")
        r.running = []
        r.instances.reconcile(running: r.running, reason: .quit)
        #expect(r.instance("a") == nil)
        r.running = ["a"]
        r.instances.launched("a")
        let a = await r.turn(in: "a", "What is my cat called?")
        #expect(said(a) == ["What is my cat called?"])
        #expect(r.lines == ["Voice: instance started a (launch)", "Voice: instance ended a (quit)", "Voice: instance started a (launch)"])
    }

    @Test func aConfiguredAppWhoseLaunchWasMissedGetsOneAtItsFirstTurn() async {
        let r = Rig()
        // Nothing announced a; it is in front when he talks.
        await r.turn(in: "a", "Hello.")
        #expect(r.instance("a") != nil)
        #expect(r.conversation.app == Self.date)
        #expect(r.lines == ["Voice: instance started a (first turn)"])
        // The front app is counted as running for that turn only: it is not ended by it.
        await r.turn(in: "a", "Again.")
        #expect(r.lines.count == 1)
    }

    @Test func aChangedConfigStartsAFreshInstanceAtTheNextTurn() async {
        let r = Rig()
        r.running = ["a"]
        r.instances.launched("a")
        await r.turn(in: "a", "My cat is called Pip.")
        let changed = HostApp(name: "date", tools: [.init(name: "date", command: "/bin/date", about: "A new about.")], folder: URL(fileURLWithPath: "/tmp"))
        r.files["a"] = .app(changed)
        let a = await r.turn(in: "a", "What is my cat called?")
        #expect(said(a) == ["What is my cat called?"])
        #expect(r.conversation.app == changed)
        #expect(r.lines.suffix(2) == ["Voice: instance ended a (config change)", "Voice: instance started a (config change)"])
        // A file that goes away, or is refused, is the plain conversation, and ends the app's instance.
        r.files["a"] = .refused("about: missing")
        await r.turn(in: "a", "Hello.")
        #expect(r.conversation.app == nil)
        #expect(r.instance("a") == nil)
        #expect(r.lines.last == "Voice: instance ended a (config change)")
    }

    @Test func aModelChangeStartsEveryInstanceAgainFreshOnNewModelObjects() async {
        let r = Rig()
        r.running = ["a", "b"]
        r.instances.reconcile(running: r.running, reason: .voiceStart)
        await r.turn(in: "a", "One.")
        await r.turn(in: "b", "Two.")
        await r.turn(in: nil, "Three.")
        let before = [r.instances.plain, r.instance("a")!, r.instance("b")!]
        let fresh = ScriptedModel([])
        r.instances.restart(makeModel: { _ in fresh })
        let after = [r.instances.plain, r.instance("a")!, r.instance("b")!]
        #expect(before.allSatisfy { $0.ended })
        #expect(after.allSatisfy { !$0.ended && $0.memory.exchanges.isEmpty && $0.model as AnyObject === fresh })
        #expect(r.conversation.current === r.instances.plain)
        #expect(r.lines.suffix(4) == ["Voice: instance ended a (model change)", "Voice: instance ended b (model change)",
                                      "Voice: instance started a (model change)", "Voice: instance started b (model change)"])
    }

    @Test func oneOfTwoCopiesQuittingKeepsTheInstance() async {
        let r = Rig()
        r.running = ["a"]
        r.instances.launched("a")  // the first copy
        r.instances.launched("a")  // the second
        await r.turn(in: "a", "My cat is called Pip.")
        r.instances.reconcile(running: r.running, reason: .quit)  // one quits; the other still runs
        let a = await r.turn(in: "a", "What is my cat called?")
        #expect(said(a).first == "My cat is called Pip.")
        #expect(r.lines == ["Voice: instance started a (launch)"])
    }

    @Test func aQuitDuringThatAppsReplyStopsItAndEndsTheInstance() async {
        let r = Rig()
        r.running = ["a"]
        r.instances.launched("a")
        r.speaker.hold = true
        r.front = "a"
        r.listener.transcript = "Tell me a story."
        await r.turns.hotkey()
        (r.conversation.current.model as! ScriptedModel).passes = [[.text("Once upon a time. There was a cat.")]]
        await r.turns.hotkey()
        await until { !r.speaker.said.isEmpty }
        r.speaker.playOne()
        #expect(r.conversation.phase == .speaking)
        r.running = []
        r.instances.reconcile(running: r.running, reason: .quit)
        #expect(r.speaker.stopped)
        #expect(r.conversation.phase == .idle)
        #expect(r.instance("a") == nil)
        // At rest the conversation lets the ended instance go: its model goes with it.
        #expect(r.conversation.current === r.instances.plain)
        #expect(r.lines.last == "Voice: instance ended a (quit)")
    }

    @Test(arguments: [Level.handsFree, .interrupt])
    func levelsTwoAndThreeRunInThePlainConversationAndLeaveAppsAlone(_ level: Level) async {
        let r = Rig()
        r.running = ["a"]
        r.instances.launched("a")
        await r.turn(in: "a", "My cat is called Pip.")
        r.front = "a"
        r.conversation.setLevel(level)
        (r.instances.plain.model as! ScriptedModel).passes = [[.text("Hello.")]]
        await r.turns.press()
        r.watcher.transcript = "What is my cat called?"
        r.watcher.hear(.started)
        await until { r.conversation.phase == .hearing }
        r.watcher.hear(.ended)
        await until { r.instances.plain.memory.exchanges.count == 1 }
        await r.conversation.waitUntilWaiting()
        #expect(r.conversation.current === r.instances.plain)
        #expect(said((r.instances.plain.model as! ScriptedModel)) == ["What is my cat called?"])
        #expect(r.instance("a")?.memory.exchanges.map(\.said) == ["My cat is called Pip."])
        #expect(r.lines == ["Voice: instance started a (launch)"])
    }
}

@Suite struct AppScriptTests {
    @Test func theFourStepsParseAndAnythingElseIsRefusedWithItsLine() throws {
        let text = "# Pip\nlaunch a\n\nturn a e2e/pip 1.aiff\nquit a\n"
        #expect(try AppScript.parse(text) == [.launch("a"), .turn("a", audio: "e2e/pip 1.aiff"), .quit("a")])
        #expect(try AppScript.parse("talk e2e/pip 1.aiff\n  talk b.aiff") == [.talk(audio: "e2e/pip 1.aiff"), .talk(audio: "b.aiff")])
        for bad in ["launch", "turn a", "talk", "quit a b", "open a"] {
            #expect(throws: HostAppError.self) { try AppScript.parse("launch a\n" + bad) }
        }
        #expect((try? AppScript.parse("launch a\nopen a")) == nil)
        do { _ = try AppScript.parse("launch a\nopen a") } catch { #expect(error.localizedDescription.hasPrefix("script line 2: open a")) }
    }
}
