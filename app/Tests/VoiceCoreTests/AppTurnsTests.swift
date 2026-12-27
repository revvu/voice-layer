import Foundation
import Testing
@testable import VoiceCore

/// One turn, one app: a level 1 turn goes to the active app (here always the app in front); levels 2 and 3 take none.
/// A turn never sets the model: the conversation keeps the one it has (his pick) in any app or none.
@MainActor
@Suite struct AppTurnsTests {
    static let date = HostApp(name: "date", tools: [.init(name: "date", command: "/bin/date", about: "date +%A prints only the weekday.")],
                              folder: URL(fileURLWithPath: "/tmp"))
    static let cal = HostApp(name: "cal", tools: [.init(name: "cal", command: "/usr/bin/cal", about: "cal prints this month's calendar.")],
                             folder: URL(fileURLWithPath: "/tmp"))

    /// The app's glue with fakes: `front` is the app in front, `files` the folder.
    @MainActor final class Rig {
        var front: String? = nil { didSet { turns.activated(front) } }
        var files: [String: HostApp.Lookup] = ["text": .app(AppTurnsTests.date), "calc": .app(AppTurnsTests.cal),
                                               "broken": .refused("about: missing")]
        var lookups: [String?] = []
        /// The running apps besides the one in front.
        var open: Set<String> = []
        var lines: [String] = []
        /// The turn-start lines: the active app and what its lookup found.
        var starts: [String] { lines.filter { !$0.hasSuffix("(front)") && !$0.hasSuffix("(name)") } }
        var instanceLines: [String] = []
        var savedLevels: [Level] = []
        let model = ScriptedModel([])
        let listener = FakeListener("")
        let speaker = FakeSpeaker()
        let watcher = FakeWatcher("")
        let log = RunLog()
        let conversation: Conversation
        let turns: AppTurns

        init() {
            conversation = Conversation(model: model, systemPrompt: "S", listener: listener, speaker: speaker, watcher: watcher)
            conversation.tail = 0.05
            turns = AppTurns(conversation: conversation)
            conversation.instances.lookup = { [unowned self] id in lookups.append(id); return files[id] ?? .none }
            conversation.instances.running = { [unowned self] in open }
            conversation.instances.log = { [unowned self] in instanceLines.append($0) }
            turns.log = { [unowned self] in lines.append($0) }
            turns.onLevel = { [unowned self] in savedLevels.append($0) }
            let log = log
            conversation.runTool = { _, args, _, _ in
                log.runs.append(args)
                return CommandResult(status: 0, stdout: log.output)
            }
        }

        /// The conversation still has the model it started with: nothing set another.
        var modelKept: Bool { conversation.model as AnyObject === model }

        /// One tap-tap turn with `app` in front: he says `text`, the reply plays, it rests.
        func turn(in app: String?, _ text: String, hotkey: Bool = true) async {
            front = app
            listener.transcript = text
            if hotkey { await turns.hotkey() } else { await turns.press() }
            #expect(conversation.phase == .hearing)
            if hotkey { await turns.hotkey() } else { await turns.press() }
            await conversation.waitUntilIdle()
        }
    }

    @Test func aLevelOneTurnGetsTheLookedUpAppAndKeepsThePickedModel() async {
        let r = Rig()
        r.model.passes = [[.text("Hi.")]]
        await r.turn(in: "text", "Hello.")
        #expect(Set(r.lookups) == ["text"])
        #expect(r.conversation.app == Self.date)
        #expect(r.modelKept)
        #expect(r.model.tools == [["run_app"]])
        #expect(r.model.requests[0].first?.content.contains("You can run date's command-line tool") == true)
        #expect(r.starts == ["Voice: active app text: date"])
    }

    @Test func theWindowsButtonStartsTheSameTurn() async {
        let r = Rig()
        r.model.passes = [[.text("Hi.")]]
        await r.turn(in: "text", "Hello.", hotkey: false)
        #expect(r.conversation.app == Self.date && r.modelKept)
    }

    @Test func aFollowingTurnWithNoFileIsPlainWithTheSameModelAndAFreshMemory() async {
        let r = Rig()
        r.model.passes = [[.text("Hi Sam.")], [.text("I don't know.")]]
        await r.turn(in: "text", "My name is Sam.")
        #expect(r.conversation.memory.exchanges.count == 1)
        await r.turn(in: "finder", "What is my name?")
        #expect(r.conversation.app == nil)
        #expect(r.modelKept)
        #expect(r.model.tools.last == [])
        #expect(r.model.requests[1] == [ChatMessage(.system, "S"), ChatMessage(.user, "What is my name?")])
        #expect(r.starts.last == "Voice: active app finder: none")
    }

    @Test func theSameAppTwiceSwapsNoModelAndKeepsMemory() async {
        let r = Rig()
        r.model.passes = [[.text("Hi Sam.")], [.text("Sam.")]]
        await r.turn(in: "text", "My name is Sam.")
        await r.turn(in: "text", "What is my name?")
        #expect(r.modelKept)
        #expect(r.starts.count == 2)  // looked up afresh each turn
        #expect(r.model.requests[1].map(\.content).suffix(3) == ["My name is Sam.", "Hi Sam.", "What is my name?"])
    }

    @Test func anotherAppStartsAFreshMemoryOnTheSameModel() async {
        let r = Rig()
        r.model.passes = [[.text("Hi Sam.")], [.text("I don't know.")]]
        await r.turn(in: "text", "My name is Sam.")
        await r.turn(in: "calc", "What is my name?")
        #expect(r.modelKept)  // the memory is the other app's own, not cleared by a model swap
        #expect(r.conversation.app == Self.cal)
        #expect(r.model.requests[1].count == 2)
        #expect(r.model.requests[1].first?.content.contains("You can run cal's command-line tool") == true)
    }

    @Test func aRefusedFileIsThePlainConversationAndTheLineNamesTheField() async {
        let r = Rig()
        r.model.passes = [[.text("Hi.")]]
        await r.turn(in: "broken", "Hello.")
        #expect(r.conversation.app == nil && r.model.tools == [[]] && r.modelKept)
        #expect(r.starts == ["Voice: active app broken: refused: about: missing"])
    }

    @Test func theTurnAfterAToolTurnLooksTheFrontAppUpAgain() async {
        let r = Rig()
        r.model.passes = [[call(["+%A"])], [.text("It's Wednesday.")], [.text("Hi.")]]
        await r.turn(in: "text", "What day of the week is it today?")
        #expect(r.log.runs == [["+%A"]])
        #expect(r.speaker.spoken == ["It's Wednesday."])
        // The next turn, from another app, looks that app up: one lookup per turn, nothing carried over.
        await r.turn(in: "calc", "Hello.")
        #expect(r.lookups.first == "text" && r.lookups.last == "calc")
        #expect(r.conversation.app == Self.cal)
        #expect(r.starts == ["Voice: active app text: date", "Voice: active app calc: cal"])
        #expect(r.modelKept)
    }

    @Test func theMicrophoneIsAskedAfterTheLookupAndARefusalStartsNoTurn() async {
        let r = Rig()
        var order: [String] = []
        r.front = "text"
        r.turns.log = { _ in order.append("lookup") }
        r.turns.mayListen = { order.append("microphone"); return false }
        await r.turns.hotkey()
        #expect(order == ["lookup", "microphone"])
        #expect(r.conversation.phase == .idle && r.modelKept)
    }

    @Test func noTurnInAnyAppOrNoneSetsTheModel() async {
        let r = Rig()
        r.model.passes = [[.text("Hi.")], [.text("Hi.")], [.text("Hi.")], [.text("Hi.")]]
        for app in ["text", "calc", "finder", "text"] {
            await r.turn(in: app, "Hello.")
            #expect(r.modelKept)
        }
        #expect(r.starts.count == 4)
    }

    @Test(arguments: [Level.handsFree, .interrupt])
    func aHotkeyTapWhilePausedAtLevelTwoOrThreeLeavesALevelOneTurnWithTheApp(_ level: Level) async {
        let r = Rig()
        r.conversation.setLevel(level)
        #expect(r.conversation.level == level && r.conversation.paused)
        r.front = "text"
        await r.turns.hotkey()
        #expect(r.conversation.level == .clickToTalk && r.conversation.phase == .hearing)
        #expect(r.turns.nextTurnApp == "date" && r.modelKept)  // the turn takes it once his words are written down
        #expect(r.savedLevels == [.clickToTalk])
        #expect(!r.watcher.watching)
    }

    @Test(arguments: [Level.handsFree, .interrupt])
    func aHotkeyTapWhileSpeakingAtLevelTwoOrThreeEndsTheReplyAndLeavesALevelOneTurnWithTheApp(_ level: Level) async {
        let r = Rig()
        r.model.passes = [[.text("One. Two. Three.")], [.text("It is.")]]
        r.speaker.hold = true
        r.conversation.setLevel(level)
        await r.turns.press()  // the pause control, from paused: listen
        #expect(r.conversation.phase == .waiting)
        r.watcher.transcript = "Tell me a story."
        r.watcher.hear(.started)
        await until { r.conversation.phase == .hearing }
        r.watcher.hear(.ended)
        await until { !r.speaker.said.isEmpty }
        r.speaker.playOne()
        #expect(r.conversation.phase == .speaking)
        #expect(r.conversation.app == nil && r.model.tools == [[]])  // levels 2 and 3 run with no app
        r.front = "text"
        await r.turns.hotkey()
        #expect(r.speaker.stopped)
        #expect(!r.watcher.watching)
        #expect(r.conversation.level == .clickToTalk && r.conversation.phase == .hearing)
        #expect(r.turns.nextTurnApp == "date")
        // The next tap sends, as at level 1.
        r.speaker.hold = false
        r.listener.transcript = "Is it Wednesday?"
        await r.turns.hotkey()
        await r.conversation.waitUntilIdle()
        #expect(r.model.tools.last == ["run_app"])
        #expect(r.conversation.app == Self.date)
        #expect(r.conversation.level == .clickToTalk)
    }

    @Test(arguments: [Level.handsFree, .interrupt])
    func levelsTwoAndThreeRunWithNoAppWhateverIsInFront(_ level: Level) async {
        let r = Rig()
        r.model.passes = [[.text("Hi.")], [.text("Hello again.")]]
        // A level 1 turn with an app first, so there is an app to lose.
        await r.turn(in: "text", "My name is Sam.")
        #expect(r.conversation.app == Self.date)
        r.conversation.setLevel(level)
        await r.turns.press()
        r.watcher.transcript = "What is my name?"
        r.watcher.hear(.started)
        await until { r.conversation.phase == .hearing }
        r.watcher.hear(.ended)
        await until { r.model.requests.count == 2 }
        await r.conversation.waitUntilWaiting()
        #expect(r.starts.count == 1)  // the hands-free turn looked nothing up
        #expect(r.conversation.app == nil)
        #expect(r.model.tools.last == [])
        #expect(r.model.requests[1] == [ChatMessage(.system, "S"), ChatMessage(.user, "What is my name?")])
    }

    @Test func aTapWhileThinkingOrSpeakingAtLevelOneIsStop() async {
        let r = Rig()
        r.model.passes = [[.text("One. Two.")]]
        r.speaker.hold = true
        r.front = "text"
        r.listener.transcript = "Talk."
        await r.turns.hotkey()
        await r.turns.hotkey()
        await until { !r.speaker.said.isEmpty }
        r.speaker.playOne()
        #expect(r.conversation.phase == .speaking)
        await r.turns.hotkey()
        #expect(r.conversation.phase == .idle && r.speaker.stopped)
        #expect(r.starts.count == 1)
    }
}
