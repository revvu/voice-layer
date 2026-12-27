import Foundation
import Testing
@testable import VoiceCore

@Suite struct HostAppTests {
    static let dateTool: [String: Any] = ["name": "date", "command": "/bin/date", "about": "date prints the date."]
    let good: [String: Any] = ["version": 2, "name": "date", "tools": [HostAppTests.dateTool]]

    func decode(_ obj: [String: Any]) throws -> HostApp {
        try HostApp.decode(JSONSerialization.data(withJSONObject: obj), folder: URL(fileURLWithPath: "/tmp"))
    }

    func refusal(_ change: (inout [String: Any]) -> Void) -> String? {
        var obj = good
        change(&obj)
        do { _ = try decode(obj); return nil } catch { return (error as? HostAppError)?.reason }
    }

    /// The first tool changed, the rest of the file as `good`.
    func toolRefusal(_ change: (inout [String: Any]) -> Void) -> String? {
        var tool = Self.dateTool
        change(&tool)
        return refusal { $0["tools"] = [tool] }
    }

    func tempFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hostapp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func theSamplesLoad() throws {
        for name in ["date", "cal"] {
            let url = repoRoot.appendingPathComponent("app/samples/\(name)/voice-layer.json")
            let obj = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            #expect(obj.keys.sorted() == ["name", "tools", "version"])
            #expect(try HostApp.load(url).name == name)
        }
        let app = try HostApp.load(repoRoot.appendingPathComponent("app/samples/date/voice-layer.json"))
        #expect(app.name == "date" && app.tools.map(\.command) == ["/bin/date"])
        // Its working folder is the file's path with .json removed.
        #expect(app.folder.standardizedFileURL == repoRoot.appendingPathComponent("app/samples/date/voice-layer").standardizedFileURL)
    }

    @Test func theClockSampleGivesTwoToolsInOrder() throws {
        let app = try HostApp.load(repoRoot.appendingPathComponent("app/samples/clock/voice-layer.json"))
        #expect(app.name == "Clock")
        #expect(app.tools.map(\.name) == ["date", "cal"])
        #expect(app.tools.map(\.command) == ["/bin/date", "/usr/bin/cal"])
    }

    @Test func aGoodFileDecodes() throws {
        let app = try decode(good)
        #expect(app.tool.name == "run_app")
        #expect(app.tool.description == "Runs date's command-line tool. date prints the date.")
    }

    /// Every file in the old shape (command and about at the top) reads why, whatever else it holds.
    @Test func aVersionOneFileIsRefusedPointingAtTheGuide() {
        let old: [String: Any] = ["version": 1, "name": "date", "command": "/bin/date", "about": "date prints the date."]
        #expect(throws: HostAppError("version: must be 2 or 3 (version 1 named one command; see docs/voice-layer-apps.md)")) {
            try decode(old)
        }
        var brindle = old
        brindle["confirm"] = "ask"
        #expect(throws: HostAppError("version: must be 2 or 3 (version 1 named one command; see docs/voice-layer-apps.md)")) {
            try decode(brindle)
        }
    }

    @Test func eachRuleRefusesAFileBreakingIt() {
        let mustBe2or3 = "version: must be 2 or 3 (version 1 named one command; see docs/voice-layer-apps.md)"
        #expect(refusal { $0["version"] = 1 } == mustBe2or3)
        #expect(refusal { $0["version"] = "2" } == mustBe2or3)
        #expect(refusal { $0["version"] = true } == mustBe2or3)
        #expect(refusal { $0["version"] = nil } == "version: missing")
        #expect(refusal { $0["name"] = nil } == "name: missing")
        #expect(refusal { $0["name"] = "" } == "name: must be a non-empty string")
        #expect(refusal { $0["tools"] = nil } == "tools: missing")
        #expect(refusal { $0["tools"] = [Any]() } == "tools: must be a non-empty list of tools")
        #expect(refusal { $0["tools"] = HostAppTests.dateTool } == "tools: must be a non-empty list of tools")
        #expect(refusal { $0["tools"] = ["date"] } == "tools[0]: must be an object")
        #expect(refusal { $0["command"] = "/bin/date" } == "command: not a field (the fields are version, name, tools)")
        #expect(refusal { _ in } == nil)
    }

    /// The goal of the attach part: version 3 adds voice, true speaks replies and false shows them as text only;
    /// a version 2 file keeps working and speaks.
    @Test func versionThreeSaysWhetherRepliesAreSpoken() throws {
        #expect(try decode(good).speaks == true)
        var v3 = good
        v3["version"] = 3
        v3["voice"] = false
        #expect(try decode(v3).speaks == false)
        v3["voice"] = true
        #expect(try decode(v3).speaks == true)
        #expect(refusal { $0["version"] = 3 } == "voice: missing (true speaks replies, false shows them as text)")
        #expect(refusal { $0["version"] = 3; $0["voice"] = "no" } == "voice: must be true or false")
        #expect(refusal { $0["version"] = 3; $0["voice"] = 0 } == "voice: must be true or false")
        #expect(refusal { $0["voice"] = false } == "voice: not a field in version 2 (version 3 adds it)")
        #expect(refusal { $0["version"] = 4; $0["voice"] = false }?.hasPrefix("version: must be 2 or 3") == true)
    }

    @Test func eachToolRuleRefusesAToolBreakingItNamingTheTool() {
        for field in ["name", "command", "about"] {
            #expect(toolRefusal { $0[field] = nil } == "tools[0].\(field): missing")
            #expect(toolRefusal { $0[field] = "" } == "tools[0].\(field): must be a non-empty string")
            #expect(toolRefusal { $0[field] = 3 } == "tools[0].\(field): must be a non-empty string")
        }
        #expect(toolRefusal { $0["confirm"] = "ask" } == "tools[0].confirm: not a field (a tool's fields are name, command, about)")
        for bad in ["Date", "1date", "-date", "da te", "date_x", String(repeating: "a", count: 33)] {
            #expect(toolRefusal { $0["name"] = bad }?.hasPrefix("tools[0].name: \(bad) must be lowercase") == true)
        }
        #expect(toolRefusal { $0["name"] = "a" + String(repeating: "-", count: 31) } == nil)
        #expect(toolRefusal { $0["command"] = "~/bin/sawmill" } == "tools[0].command: must be an absolute path (no ~)")
        #expect(toolRefusal { $0["command"] = "bin/date" } == "tools[0].command: must be an absolute path (no ~)")
        #expect(toolRefusal { $0["command"] = "/no/such/tool" } == "tools[0].command: /no/such/tool is not an executable file")
        #expect(toolRefusal { $0["command"] = "/bin" } == "tools[0].command: /bin is not an executable file")
        #expect(toolRefusal { $0["command"] = "/etc/hosts" } == "tools[0].command: /etc/hosts is not an executable file")
        // The second tool is named in its refusal; a name may not repeat.
        let cal: [String: Any] = ["name": "cal", "command": "/usr/bin/cal", "about": "cal prints a calendar."]
        #expect(refusal { $0["tools"] = [HostAppTests.dateTool, cal, HostAppTests.dateTool] }
            == "tools[2].name: date is already the name of another tool")
        #expect(refusal { $0["tools"] = [HostAppTests.dateTool, cal.merging(["command": "/no/cal"]) { $1 }] }
            == "tools[1].command: /no/cal is not an executable file")
    }

    /// "Never a shell" is a lint on the file: a command whose resolved path is in /etc/shells is refused.
    @Test(arguments: ["/bin/sh", "/bin/zsh"])
    func aShellIsRefused(_ shell: String) {
        #expect(toolRefusal { $0["command"] = shell }
            == "tools[0].command: \(shell) is a shell (listed in /etc/shells); name a program, not a shell")
    }

    @Test func aLinkToAShellIsRefused() throws {
        let dir = try tempFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let link = dir.appendingPathComponent("tool")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/bin/bash")
        #expect(toolRefusal { $0["command"] = link.path }
            == "tools[0].command: \(link.path) is a shell (listed in /etc/shells); name a program, not a shell")
    }

    /// A #! script is a program like any other: accepted, and run with an argument list its shell never re-reads.
    @Test func aShebangScriptIsAcceptedAndItsArgumentStaysOneString() async throws {
        let dir = try tempFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let script = dir.appendingPathComponent("echo-first")
        try Data("#!/bin/sh\nprintf '%s\\n' \"$1\"\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let app = try decode(["version": 2, "name": "s",
                              "tools": [["name": "echo-first", "command": script.path, "about": "x."]]])
        #expect(app.tools.first?.command == script.path)
        let r = await CommandRunner.run(script.path, ["a b;c"], in: dir)
        #expect(r.status == 0)
        #expect(r.stdout == "a b;c\n")
    }

    @Test func notJSONIsRefused() {
        #expect(throws: HostAppError.self) {
            try HostApp.decode(Data("version: 2".utf8), folder: URL(fileURLWithPath: "/tmp"))
        }
    }

    @Test func argumentsAreAListOfStrings() throws {
        let app = try decode(good)
        func args(_ s: String, name: String = "run_app") -> [String]? {
            app.target(of: ToolCall(id: "x", name: name, arguments: s))?.args
        }
        #expect(args(#"{"args":["+%A"]}"#) == ["+%A"])
        #expect(args(#"{"args":[]}"#) == [])
        #expect(args("") == [])
        #expect(args(#"{"args":"+%A"}"#) == nil)
        #expect(args(#"{"args":[1]}"#) == nil)
        #expect(args(#"{"args":["x"]}"#, name: "shell") == nil)
        // One tool: the call may name it, or leave it out; anything else runs nothing.
        #expect(args(#"{"tool":"date","args":["+%A"]}"#) == ["+%A"])
        #expect(args(#"{"tool":"cal","args":["+%A"]}"#) == nil)
        #expect(args(#"{"tool":3,"args":["+%A"]}"#) == nil)
    }

    @Test func aOneStringCallIsSplitAsACommandLine() throws {
        let app = try decode(good)
        func args(_ list: [String]) -> [String]? {
            let json = String(data: try! JSONSerialization.data(withJSONObject: ["args": list]), encoding: .utf8)!
            return app.target(of: ToolCall(id: "x", name: HostApp.toolName, arguments: json))?.args
        }
        #expect(args(["list --date 2026-12-03"]) == ["list", "--date", "2026-12-03"])
        #expect(args([#"add --title "Deep Work" --date 2026-12-03"#]) == ["add", "--title", "Deep Work", "--date", "2026-12-03"])
        #expect(args(["'+%A %H:%M'"]) == ["+%A %H:%M"])
        // An unbalanced quote leaves the call as given: the command's own error goes back to the model.
        #expect(args([#"add --title "Deep Work"#]) == [#"add --title "Deep Work"#])
        // Two or more strings, spaces and quotes included, and an empty list run exactly as given.
        #expect(args(["add", "--title", "Deep Work"]) == ["add", "--title", "Deep Work"])
        #expect(args(["+%A %H:%M", "x"]) == ["+%A %H:%M", "x"])
        #expect(args([#""quoted""#, "a b"]) == [#""quoted""#, "a b"])
        #expect(args([]) == [])
    }

    @Test func theToolDescribesTheOneStringRule() throws {
        let props = try decode(good).tool.parameters["properties"] as? [String: any Sendable]
        let args = props?["args"] as? [String: any Sendable]
        #expect((args?["description"] as? String)?.contains("A list of one string is split into arguments the way a shell splits a command line") == true)
    }
}

/// What the model reads: a one-tool app exactly as before tools became a list, a several-tool app naming them.
@Suite struct HostAppSpecTests {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")

    /// A spec as the OpenAI-style client and voice-tools send it; config (the file's path) is not sent.
    func encoded(_ spec: ToolSpec) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["name": spec.name, "description": spec.description,
                                                    "parameters": spec.parameters], options: [.sortedKeys])
    }

    /// The fixtures were written by the base (f13e7bd), from the same sample, before tools became a list.
    @Test func aOneToolAppReadsByteForByteAsTheBase() throws {
        let app = try HostApp.load(repoRoot.appendingPathComponent("app/samples/date/voice-layer.json"))
        #expect(try encoded(app.tool) == Data(contentsOf: Self.fixtures.appendingPathComponent("date-run_app.json")))
        // The base's prompt, then the one sentence on held commands that one spoken yes for a batch added.
        #expect(Data(app.systemPrompt("BASE").utf8) == (try Data(contentsOf: Self.fixtures.appendingPathComponent("date-system-prompt.txt")))
                + Data((" " + HostApp.heldSentence).utf8))
        #expect(app.badArguments == "not run: call run_app with {\"args\": [strings]}")
    }

    @Test func aSeveralToolAppNamesThemAndTakesWhichOne() throws {
        let app = try HostApp.load(repoRoot.appendingPathComponent("app/samples/clock/voice-layer.json"))
        let spec = app.tool
        #expect(spec.name == "run_app")
        #expect(spec.description == "Runs one of Clock's command-line tools, named in tool. "
            + "date: date prints the current date and time; date +%A prints only the weekday. "
            + "cal: cal prints this month's calendar; cal -y prints the whole year.")
        let props = try #require(spec.parameters["properties"] as? [String: any Sendable])
        let tool = try #require(props["tool"] as? [String: any Sendable])
        #expect(tool["enum"] as? [String] == ["date", "cal"])
        #expect(spec.parameters["required"] as? [String] == ["tool", "args"])
        #expect(app.systemPrompt("S").hasPrefix("S\n\nYou can run Clock's command-line tools with run_app, naming the tool; "))
        #expect(app.badArguments == "not run: call run_app with {\"tool\": one of date, cal, \"args\": [strings]}")
    }
}

@Suite struct CommandRunnerTests {
    let folder = URL(fileURLWithPath: NSTemporaryDirectory())

    @Test func runsDateAndReturnsTheWeekday() async {
        let r = await CommandRunner.run("/bin/date", ["+%A"], in: folder)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE"
        #expect(r.status == 0)
        #expect(r.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == f.string(from: Date()))
        #expect(r.forModel.hasPrefix("exit status: 0\nstdout:\n"))
        #expect(r.succeeded)
    }

    @Test func anArgumentIsOneLiteralStringNeverAShell() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("runner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let marker = dir.appendingPathComponent("x").path
        let r = await CommandRunner.run("/bin/echo", ["; touch \(marker)"], in: dir)
        #expect(r.status == 0)
        #expect(r.stdout == "; touch \(marker)\n")
        #expect(!FileManager.default.fileExists(atPath: marker))
        // The same check finds the file when a shell does run it.
        let shell = await CommandRunner.run("/bin/sh", ["-c", "true; touch \(marker)"], in: dir)
        #expect(shell.status == 0 && FileManager.default.fileExists(atPath: marker))
    }

    @Test func runsInTheConfigFolder() async {
        let r = await CommandRunner.run("/bin/pwd", [], in: URL(fileURLWithPath: "/usr"))
        #expect(r.stdout == "/usr\n")
    }

    @Test func stopsAToolAtTheTimeLimit() async {
        let r = await CommandRunner.run("/bin/sleep", ["30"], in: folder)
        #expect(r.timedOut)
        #expect(r.seconds >= 10 && r.seconds < 30)
        #expect(r.status == nil)
        #expect(r.forModel.hasPrefix(CommandResult.failedLine + "\ntimed out after 10 s and was stopped\n"))
    }

    @Test func cutsOutputAtFourThousandCharacters() async {
        let r = await CommandRunner.run("/bin/sh", ["-c", "yes abcdefghi | head -c 20000; yes E | head -c 9000 >&2"], in: folder)
        #expect(r.stdout.count == 4000 && r.stdoutCut)
        #expect(r.stderr.count == 4000 && r.stderrCut)
        #expect(r.forModel.contains("stdout: (cut at 4000 characters)"))
        let small = await CommandRunner.run("/bin/echo", ["hi"], in: folder)
        #expect(!small.stdoutCut && !small.stderrCut)
    }

    @Test func aMissingExecutableFailsWithoutRunningAnything() async {
        let r = await CommandRunner.run("/no/such/tool", [], in: folder)
        #expect(r.failure != nil && r.status == nil)
    }
}
