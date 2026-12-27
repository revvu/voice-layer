import Foundation
import Testing
@testable import VoiceCore

/// The jev setting of the prototype wake mode (UserDefaults wakeMode = jev): at level 2 a segment that opens with an
/// open app's name is that app's turn with no Jev call; any other segment's text goes to Jev with two questions, and
/// a "said to Voice?" score at or above the threshold is a turn for the app Jev names, else for the active app; a
/// lower score, or a failed call, drops it as the name setting drops a segment. A turn Jev sends to an app makes it the
/// active app, as naming it does. Routing replays responses recorded from live calls (Fixtures/jev-*.json, recorded by
/// experiments/wake/record_jev_fixtures.py with the same apps and wording, saved without the key).
@MainActor
@Suite struct JevWakeTests {
    static let listAbout = "A shopping list, one item per line. show prints it; add ITEM... adds items; remove ITEM... removes items, named exactly as show prints them, all in one call."
    static let kestrel = HostApp(name: "Kestrel", tools: [.init(name: "list", command: "/bin/echo", about: listAbout)],
                                 folder: URL(fileURLWithPath: "/tmp"))
    static let heron = HostApp(name: "Heron", tools: [.init(name: "date", command: "/bin/date",
                                                            about: "date prints the current date and time; date +%A prints only the weekday.")],
                               folder: URL(fileURLWithPath: "/tmp"))
    static let token = "ts-test-key-not-real-0123456789"

    nonisolated static func recorded(_ name: String) -> Data {
        try! Data(contentsOf: fixtures.appendingPathComponent("jev-\(name).json"))
    }

    /// A recorded response with its "said to Voice?" score replaced, for a score no live call gave.
    nonisolated static func recorded(_ name: String, addressed: Double) -> Data {
        var obj = try! JSONSerialization.jsonObject(with: recorded(name)) as! [String: Any]
        var answers = obj["answers"] as! [String: Any]
        var a = answers["addressed"] as! [String: Any]
        a["noul"] = addressed
        answers["addressed"] = a
        obj["answers"] = answers
        return try! JSONSerialization.data(withJSONObject: obj)
    }

    /// Answers each Jev request with a recorded response, a status, an error or a stall, and keeps every request.
    final class FakeTypeSafe: @unchecked Sendable {
        enum Reply { case recorded(String), status(Int), error(URLError), stall, addressed(Double, from: String) }
        var reply: Reply = .recorded("kestrel")
        var requests: [URLRequest] = []

        var send: JevClient.Send {
            { [self] req in
                requests.append(req)
                switch reply {
                case .recorded(let name):
                    return (JevWakeTests.recorded(name), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                case .addressed(let score, let name):
                    return (JevWakeTests.recorded(name, addressed: score), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                case .status(let code):
                    return (Data(#"{"detail":"no"}"#.utf8), HTTPURLResponse(url: req.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
                case .error(let e):
                    throw e
                case .stall:
                    try await Task.sleep(for: .seconds(30))
                    throw URLError(.cancelled)
                }
            }
        }

        func body(_ i: Int = 0) -> [String: Any] {
            try! JSONSerialization.jsonObject(with: requests[i].httpBody!) as! [String: Any]
        }
    }

    @MainActor final class Rig {
        let running: Set<String> = ["com.example.kestrel", "com.example.heron", "finder"]
        let files: [String: HostApp] = ["com.example.kestrel": JevWakeTests.kestrel, "com.example.heron": JevWakeTests.heron]
        var lines: [String] = []
        var records: [TurnRecord] = []
        var states: [TurnState] = []
        let speaker = FakeSpeaker()
        let listener = FakeListener("")
        let watcher = FakeWatcher("")
        let typesafe = FakeTypeSafe()
        let instances: AppInstances
        let conversation: Conversation
        let turns: AppTurns

        init(mode: AppTurns.WakeMode? = .jev, key: String? = JevWakeTests.token, timeout: TimeInterval = 2) async {
            instances = AppInstances { _ in ScriptedModel([]) }
            conversation = Conversation(instances: instances, systemPrompt: "S", listener: listener, speaker: speaker, watcher: watcher)
            conversation.tail = 0.05
            turns = AppTurns(conversation: conversation)
            instances.lookup = { [unowned self] id in files[id].map { .app($0) } ?? .none }
            instances.running = { [unowned self] in running }
            instances.log = { [unowned self] in lines.append($0) }
            turns.configs = { [unowned self] in files.sorted { $0.key < $1.key }.map { .init(id: $0.key, name: $0.value.name) } }
            turns.log = { [unowned self] in lines.append($0) }
            conversation.log = { [unowned self] in lines.append($0) }
            turns.jevKey = { key }
            turns.jevSend = typesafe.send
            turns.jevTimeout = timeout
            turns.wakeMode = mode
            instances.reconcile(running: running, reason: .voiceStart)
            turns.activated("finder", .start)
            conversation.onTurnEnd = { [unowned self] in records.append($0) }
            conversation.setLevel(.handsFree)
            await conversation.press()  // the pause control, from paused: listen
            conversation.onState = { [unowned self] in states.append($0) }
        }

        func model(_ id: String?) -> ScriptedModel {
            (id.flatMap { instances.apps[$0] } ?? instances.plain).model as! ScriptedModel
        }

        var modelCalls: Int { ([instances.plain] + instances.apps.values).map { ($0.model as! ScriptedModel).requests.count }.reduce(0, +) }

        func segment(_ text: String) async {
            watcher.transcript = text
            watcher.hear(.started)
            await until { self.conversation.phase == .hearing }
            watcher.hear(.ended)
        }

        var wakeLines: [String] { lines.filter { $0.hasPrefix("Voice: wake ") } }
        var jevLines: [String] { lines.filter { $0.hasPrefix("Voice: jev ") } }

        /// One segment Jev answers with `reply`, expected to be dropped: waits for its wake line.
        func dropped(_ text: String, _ reply: FakeTypeSafe.Reply) async {
            await conversation.waitUntilWaiting()
            try? await Task.sleep(for: .milliseconds(100))  // past the voice's tail
            typesafe.reply = reply
            let before = wakeLines.count
            await segment(text)
            await until({ self.wakeLines.count > before })
            await until { self.conversation.phase == .waiting }
        }
    }

    @Test func theRequestHoldsTheSegmentAndBothQuestionsWithOneOptionPerOpenAppAndNone() async throws {
        let r = await Rig()
        r.model("com.example.kestrel").passes = [[.text("Added.")]]
        await r.segment("Add milk to my shopping list.")
        await until { r.records.count == 1 }
        #expect(r.typesafe.requests.count == 1)
        let req = r.typesafe.requests[0]
        #expect(req.url == JevClient.endpoint)
        #expect(req.httpMethod == "POST")
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer \(JevWakeTests.token)")
        let body = r.typesafe.body()
        #expect(body["model"] as? String == "jev-latest")
        #expect(body["state"] as? String == "Add milk to my shopping list.")
        let questions = try #require(body["questions"] as? [String: [String: Any]])
        #expect(Set(questions.keys) == ["addressed", "app"])
        #expect(questions["addressed"]?["type"] as? String == "noul")
        #expect(questions["addressed"]?["instructions"] as? String == JevClient.addressedQuestion)
        #expect(questions["app"]?["type"] as? String == "choice")
        let criteria = try #require(questions["app"]?["criteria"] as? [String: String])
        // One criterion per open app with a config (finder has none), plus none.
        #expect(Set(criteria.keys) == ["com.example.kestrel", "com.example.heron", "none"])
        #expect(criteria["com.example.kestrel"] == "Kestrel: \(JevWakeTests.listAbout)")
        #expect(criteria["com.example.heron"] == "Heron: date prints the current date and time; date +%A prints only the weekday.")
    }

    @Test func anAppsDescriptionIsCutTo300Characters() {
        let long = HostApp(name: "Long", tools: [.init(name: "t", command: "/bin/echo", about: String(repeating: "x", count: 500))],
                           folder: URL(fileURLWithPath: "/tmp"))
        #expect(JevClient.App(id: "l", app: long).description.count == 300)
    }

    @Test func aConfidentYesIsATurnInTheChosenAppWithHisWordsUnchanged() async {
        let r = await Rig()
        r.model("com.example.kestrel").passes = [[.text("Added.")]]
        await r.segment("Add milk to my shopping list.")
        await until { r.records.count == 1 }
        await r.conversation.waitUntilWaiting()
        #expect(r.records.first?.said == "Add milk to my shopping list.")
        #expect(r.records.first?.reply == "Added.")
        #expect(r.model("com.example.kestrel").requests.count == 1)
        #expect(r.model("com.example.kestrel").requests.first?.last?.content == "Add milk to my shopping list.")
        #expect(r.model(nil).requests.isEmpty && r.model("com.example.heron").requests.isEmpty)
        #expect(r.turns.route == .jev)
        #expect(r.states == [.thinking, .speaking, .listening])
        #expect(r.wakeLines.count == 1 && r.wakeLines[0].hasPrefix("Voice: wake named com.example.kestrel via jev "))
        #expect(r.jevLines.count == 1)
        #expect(r.jevLines[0].hasPrefix("Voice: jev addressed 0.93 app com.example.kestrel 0.97 HTTP 200 "))
        #expect(r.jevLines[0].hasSuffix(" tokens 439/66 jev-1.14.0"))
    }

    @Test func jevPicksTheOtherOpenAppWhenTheWordsAreForIt() async {
        let r = await Rig()
        r.typesafe.reply = .recorded("heron")
        r.model("com.example.heron").passes = [[.text("Wednesday.")]]
        await r.segment("What day of the week is it?")
        await until { r.records.count == 1 }
        #expect(r.records.first?.reply == "Wednesday.")
        #expect(r.model("com.example.heron").requests.count == 1)
        #expect(r.model("com.example.kestrel").requests.isEmpty)
    }

    /// A turn that lands in an app's conversation makes that app the active app, whether he named it or Jev picked it
    /// (his decision B of Dec 8).
    @Test func jevNamingAnAppMakesItTheActiveApp() async {
        let r = await Rig()
        r.turns.activated("com.example.heron")
        r.model("com.example.kestrel").passes = [[.text("Added.")]]
        await r.segment("Add milk to my shopping list.")
        await until { r.records.count == 1 }
        await r.conversation.waitUntilWaiting()
        #expect(r.model("com.example.kestrel").requests.count == 1)
        #expect(r.turns.activeApp == "com.example.kestrel")
        #expect(r.lines.contains("Voice: active app com.example.kestrel (jev)"))
    }

    /// One level 1 turn: the hotkey ends what runs, switches to level 1 and listens; its second tap sends.
    func followUp(_ r: Rig, _ text: String) async {
        r.listener.transcript = text
        let before = r.records.count
        await r.turns.hotkey()
        await r.turns.hotkey()
        await until { r.records.count > before }
        await r.conversation.waitUntilIdle()
    }

    /// The study's lead 2, turned: after Jev sends a hands-free turn to Kestrel while Heron is in front, a level 1
    /// follow-up that names no app stays with Kestrel.
    @Test func afterJevPicksKestrelALevel1FollowUpStaysWithKestrel() async {
        let r = await Rig()
        r.turns.activated("com.example.heron")
        r.model("com.example.kestrel").passes = [[.text("Added.")], [.text("Eggs added.")]]
        await r.segment("Add milk to my shopping list.")
        await until { r.records.count == 1 }
        await r.conversation.waitUntilWaiting()
        await followUp(r, "And eggs too.")
        #expect(r.conversation.level == .clickToTalk)
        #expect(r.model("com.example.kestrel").requests.map { $0.last?.content } == ["Add milk to my shopping list.", "And eggs too."])
        #expect(r.model("com.example.heron").requests.isEmpty && r.model(nil).requests.isEmpty)
    }

    /// Naming the app at level 2 moved the active app before this change too, so its follow-up stays with it.
    @Test func afterNamingKestrelAtLevel2ALevel1FollowUpStaysWithKestrel() async {
        let r = await Rig()
        r.turns.activated("com.example.heron")
        r.model("com.example.kestrel").passes = [[.text("Added.")], [.text("Eggs added.")]]
        await r.segment("Kestrel, add milk.")
        await until { r.records.count == 1 }
        await r.conversation.waitUntilWaiting()
        #expect(r.typesafe.requests.isEmpty)
        await followUp(r, "And eggs too.")
        #expect(r.model("com.example.kestrel").requests.map { $0.last?.content } == ["Kestrel, add milk.", "And eggs too."])
    }

    /// Focusing still wins when it happens last: after Jev picks Kestrel, the Mac brings Heron to the front, and the
    /// next turn goes to Heron.
    @Test func afterJevPicksKestrelBringingHeronToTheFrontSendsTheNextTurnToHeron() async {
        let r = await Rig()
        r.turns.activated("com.example.heron")
        r.model("com.example.kestrel").passes = [[.text("Added.")]]
        r.model("com.example.heron").passes = [[.text("Wednesday.")]]
        await r.segment("Add milk to my shopping list.")
        await until { r.records.count == 1 }
        await r.conversation.waitUntilWaiting()
        #expect(r.turns.activeApp == "com.example.kestrel")
        r.turns.activated("com.example.heron")
        #expect(r.lines.last == "Voice: active app com.example.heron (front)")
        await followUp(r, "What day is it?")
        #expect(r.model("com.example.heron").requests.map { $0.last?.content } == ["What day is it?"])
        #expect(r.model("com.example.kestrel").requests.count == 1)
    }

    /// The study's row 14, unchanged: Jev names no app and the app in front has no config, so the turn is the plain
    /// conversation and the active app stays.
    @Test func jevNamingNoAppWithAnAppInFrontWithoutAConfigGoesPlain() async {
        let r = await Rig()
        r.typesafe.reply = .addressed(0.9, from: "none")
        r.model(nil).passes = [[.text("Noted.")]]
        await r.segment("Add milk to my shopping list.")
        await until { r.records.count == 1 }
        await r.conversation.waitUntilWaiting()
        #expect(r.model(nil).requests.map { $0.last?.content } == ["Add milk to my shopping list."])
        #expect(r.model("com.example.kestrel").requests.isEmpty)
        #expect(r.turns.activeApp == "finder")
        #expect(r.turns.route == .active)
    }

    @Test func aSegmentOpeningWithAnOpenAppsNameGoesToThatAppWithNoJevCall() async {
        let r = await Rig()
        r.model("com.example.heron").passes = [[.text("Wednesday.")]]
        await r.segment("Heron, what day is it?")
        await until { r.records.count == 1 }
        await r.conversation.waitUntilWaiting()
        #expect(r.typesafe.requests.isEmpty && r.jevLines.isEmpty)
        #expect(r.model("com.example.heron").requests.count == 1)
        #expect(r.turns.activeApp == "com.example.heron")
        #expect(r.turns.route == .name)
        #expect(r.wakeLines.count == 1 && r.wakeLines[0].hasPrefix("Voice: wake named com.example.heron via name "))
    }

    /// Jev's "which app?" answers "none" on most of his turns (Dec 4): a turn it scores as said to Voice goes to the
    /// app in front.
    @Test func saidToVoiceWithNoAppNamedGoesToTheAppInFront() async {
        let r = await Rig()
        r.turns.activated("com.example.heron")
        r.model("com.example.heron").passes = [[.text("Wednesday.")]]
        r.typesafe.reply = .addressed(0.9, from: "none")
        await r.segment("What day is it?")
        await until { r.records.count == 1 }
        await r.conversation.waitUntilWaiting()
        #expect(r.typesafe.requests.count == 1)
        #expect(r.model("com.example.heron").requests.count == 1)
        #expect(r.turns.activeApp == "com.example.heron")
        #expect(r.turns.route == .active)
        #expect(r.wakeLines.count == 1 && r.wakeLines[0].hasPrefix("Voice: wake named com.example.heron via front "))
    }

    /// The default line is 0.56, his pick on Dec 7 (experiments/turn/app-wake.md).
    @Test func theDefaultLineIs056() async {
        let r = await Rig()
        #expect(r.turns.jevThreshold == 0.56)
    }

    /// The line is "at or above", as experiments/turn/wake.py scored it.
    @Test func aScoreOfExactlyTheThresholdMakesATurn() async {
        let r = await Rig()
        r.turns.activated("com.example.kestrel")
        r.model("com.example.kestrel").passes = [[.text("Added.")]]
        r.typesafe.reply = .addressed(0.56, from: "none")
        await r.segment("Add milk to my shopping list.")
        await until { r.records.count == 1 }
        #expect(r.records.first?.reply == "Added.")
        #expect(r.model("com.example.kestrel").requests.count == 1)
    }

    @Test func aScoreJustBelowTheThresholdDrops() async {
        let r = await Rig()
        await r.dropped("Add milk to my shopping list.", .addressed(0.55, from: "kestrel"))
        expectDropped(r, words: "milk")
    }

    /// Every way the segment is not a turn (a low score, a failed call) drops it: no model call, nothing shown or kept.
    func expectDropped(_ r: Rig, words: String) {
        #expect(r.modelCalls == 0)
        #expect(r.records.isEmpty)
        #expect(r.states.isEmpty)  // the shown state never left listening
        #expect(r.speaker.said.isEmpty)
        #expect(r.instances.plain.memory.exchanges.isEmpty)
        #expect(r.instances.apps.values.allSatisfy { $0.memory.exchanges.isEmpty })
        #expect(r.wakeLines.allSatisfy { $0.hasPrefix("Voice: wake dropped ") })
        #expect(!r.lines.joined().contains(words))
        #expect(r.turns.activeApp == "finder")
    }

    @Test func aLowProbabilityThatHeIsTalkingToAnAppDropsTheSegment() async {
        let r = await Rig()
        await r.dropped("We should add milk to the list later.", .recorded("low"))  // addressed 0.23, Kestrel 0.88
        expectDropped(r, words: "add milk")
        #expect(r.jevLines.first?.hasPrefix("Voice: jev addressed 0.23 app com.example.kestrel ") == true)
    }

    /// jevThreshold gates "said to Voice?" only: here 0.93 falls short of 0.98.
    @Test func aRaisedThresholdDropsTheSegment() async {
        let r = await Rig()
        r.turns.jevThreshold = 0.98
        await r.dropped("Add milk to my shopping list.", .recorded("kestrel"))
        expectDropped(r, words: "milk")
    }

    /// The false wake the 0.56 line exists for (experiments/turn/app-wake.md): a remark to someone else that Jev scores
    /// 0.55 with no app woke the app in front at 0.5, and is dropped at the default line.
    @Test func aRemarkScoredJustUnderTheDefaultLineIsDropped() async {
        let r = await Rig()
        await r.dropped("Can you pass me the remote?", .recorded("none"))  // addressed 0.55, none 1.0
        expectDropped(r, words: "remote")
    }

    @Test func chatterIsDropped() async {
        let r = await Rig()
        await r.dropped("So I was telling Sam about the zeppelin trip.", .recorded("chatter"))
        expectDropped(r, words: "zeppelin")
    }

    @Test(arguments: [500, 429, 401])
    func anErrorStatusDropsTheSegmentAndLogsIt(_ code: Int) async {
        let r = await Rig()
        await r.dropped("Add milk to my shopping list.", .status(code))
        expectDropped(r, words: "milk")
        #expect(r.jevLines.count == 1 && r.jevLines[0].hasPrefix("Voice: jev HTTP \(code) "))
        // Listening goes on: the next segment is decided afresh.
        r.typesafe.reply = .recorded("kestrel")
        r.model("com.example.kestrel").passes = [[.text("Added.")]]
        await r.segment("Add milk to my shopping list.")
        await until { r.records.count == 1 }
        #expect(r.records.first?.reply == "Added.")
    }

    @Test func aNetworkErrorDropsTheSegment() async {
        let r = await Rig()
        await r.dropped("Add milk to my shopping list.", .error(URLError(.notConnectedToInternet)))
        expectDropped(r, words: "milk")
        #expect(r.jevLines.first?.hasPrefix("Voice: jev HTTP none ") == true)
    }

    @Test func aCallOverTheTimeoutDropsTheSegment() async {
        let r = await Rig(timeout: 0.3)
        await r.dropped("Add milk to my shopping list.", .stall)
        expectDropped(r, words: "milk")
        #expect(r.jevLines.first?.hasSuffix("(timed out)") == true)
    }

    @Test func withNoKeyItSaysSoOnceAndDropsEverySegmentWithNoCall() async {
        let r = await Rig(key: nil)
        #expect(r.lines.contains { $0.hasPrefix("Voice: jev has no TypeSafe key") })
        await r.segment("Add milk to my shopping list.")
        await until { r.records.count == 1 }
        await r.conversation.waitUntilWaiting()
        #expect(r.speaker.said == ["No TypeSafe key."])
        #expect(r.modelCalls == 0)
        r.states.removeAll()
        await r.dropped("Add eggs to my shopping list.", .recorded("kestrel"))
        await r.dropped("Read me the shopping list.", .recorded("kestrel"))
        #expect(r.typesafe.requests.isEmpty)
        #expect(r.speaker.said == ["No TypeSafe key."])
        #expect(r.modelCalls == 0 && r.records.count == 1 && r.states.isEmpty)
    }

    @Test func theKeyNeverAppearsInALogLine() async {
        let r = await Rig()
        r.model("com.example.kestrel").passes = [[.text("Added.")]]
        await r.segment("Add milk to my shopping list.")
        await until { r.records.count == 1 }
        await r.conversation.waitUntilWaiting()
        await r.dropped("Add milk.", .status(401))
        await r.dropped("Add milk.", .error(URLError(.timedOut)))
        #expect(!r.lines.isEmpty)
        #expect(!r.lines.joined(separator: "\n").contains(JevWakeTests.token))
        #expect(!r.lines.joined(separator: "\n").contains(String(JevWakeTests.token.prefix(8))))
    }

    @Test func theNameSettingNeverCallsJev() async {
        let r = await Rig(mode: .name)
        r.model("com.example.kestrel").passes = [[.text("Added.")]]
        await r.segment("Kestrel, add milk.")
        await until { r.records.count == 1 }
        await r.dropped("Add milk to my shopping list.", .recorded("kestrel"))
        #expect(r.typesafe.requests.isEmpty)
        #expect(r.jevLines.isEmpty)
    }

    @Test func withTheModeOffJevIsNeverCalledAndEverySegmentIsAPlainTurn() async {
        let r = await Rig(mode: nil)
        await r.segment("So I was telling Sam about the trip.")
        await until { r.records.count == 1 }
        #expect(r.model(nil).requests.count == 1)
        #expect(r.typesafe.requests.isEmpty)
        #expect(r.wakeLines.isEmpty && r.jevLines.isEmpty)
    }

    @Test func parsingAResponseReadsBothAnswersTheVersionAndTheTokens() throws {
        let a = try #require(JevClient.parse(JevWakeTests.recorded("heron")))
        #expect(a.addressed == 0.86 && a.app == "com.example.heron" && a.appProbability == 0.93)
        #expect(a.version == "jev-1.14.0" && a.inputTokens == 440 && a.outputTokens == 65)
        #expect(JevClient.parse(Data("{}".utf8)) == nil)
    }
}
