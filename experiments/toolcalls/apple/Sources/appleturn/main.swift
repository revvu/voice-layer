// Apple's own turn with Voice's tool: would Apple's on-device model use the app's command if Voice wired it up?
//
// What it is for: Voice's AppleModel ignores tools (FoundationModels runs a tool itself, inside its own session, so
// the call cannot pass through Voice's Conversation). This program gives FoundationModels Voice's one tool,
// run_app, with the same description and a hand-built GenerationSchema for args (the @Generable macros do not build
// under the Command Line Tools), runs the same wrappers, answers in Voice's output layout, refuses past three calls,
// and logs each call. It is Apple's own turn, not Voice's. Why no library: it is FoundationModels and Process.
//
// appleturn --name N --about A --command PATH --system FILE --text T --log CALLS.jsonl
// prints one JSON line: reply, first_text_s, total_s, error.

import Foundation
import FoundationModels

final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func next() -> Int { lock.withLock { n += 1; return n } }
}

struct RunApp: Tool {
    let name = "run_app"
    let description: String
    let command: String
    let log: String
    let calls: Calls
    let parameters: GenerationSchema

    typealias Arguments = GeneratedContent

    init(appName: String, about: String, command: String, log: String) throws {
        description = "Runs \(appName)'s command-line tool. \(about)"
        self.command = command
        self.log = log
        calls = Calls()
        let args = DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: String.self))
        let root = DynamicGenerationSchema(name: "RunAppArguments", description: "run_app's arguments", properties: [
            DynamicGenerationSchema.Property(name: "args", description: "The arguments after the command, one string each.", schema: args)
        ])
        parameters = try GenerationSchema(root: root, dependencies: [])
    }

    func write(_ entry: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]) else { return }
        if let h = FileHandle(forWritingAtPath: log) {
            h.seekToEndOfFile(); h.write(data); h.write(Data("\n".utf8)); try? h.close()
        } else {
            FileManager.default.createFile(atPath: log, contents: data + Data("\n".utf8))
        }
    }

    func call(arguments: GeneratedContent) async throws -> String {
        let args: [String]
        do { args = try arguments.value([String].self, forProperty: "args") } catch {
            write(["t": Date().timeIntervalSince1970, "args": NSNull(), "raw": arguments.jsonString, "ran": false, "limited": false])
            return "not run: call run_app with {\"args\": [strings]}"
        }
        if calls.next() > 3 {
            write(["t": Date().timeIntervalSince1970, "args": args, "ran": false, "limited": true])
            return "limit reached: answer now"
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: command)
        p.arguments = args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        let start = Date()
        var status: Int32? = nil
        var stdout = "", stderr = ""
        do {
            try p.run()
            let o = out.fileHandleForReading.readDataToEndOfFile()
            let e = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            status = p.terminationStatus
            stdout = String(decoding: o.prefix(16000), as: UTF8.self)
            stderr = String(decoding: e.prefix(16000), as: UTF8.self)
        } catch {
            stderr = "could not run: \(error)"
        }
        write(["t": Date().timeIntervalSince1970, "args": args, "ran": true, "limited": false,
               "exit_status": status.map { Int($0) } ?? NSNull(), "stdout": stdout, "stderr": stderr,
               "run_s": Date().timeIntervalSince(start)])
        return ["exit status: " + (status.map(String.init) ?? "none"), "stdout:", String(stdout.prefix(4000)),
                "stderr:", String(stderr.prefix(4000))].joined(separator: "\n")
    }
}

func option(_ name: String) -> String {
    let a = CommandLine.arguments
    guard let i = a.firstIndex(of: "--" + name), i + 1 < a.count else {
        FileHandle.standardError.write(Data("missing --\(name)\n".utf8)); exit(2)
    }
    return a[i + 1]
}

func emit(_ obj: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
}

let appName = option("name"), about = option("about"), command = option("command")
let system = try String(contentsOfFile: option("system"), encoding: .utf8)
let text = option("text"), log = option("log")

if case .unavailable(let r) = SystemLanguageModel.default.availability {
    emit(["error": "unavailable: \(r)"]); exit(1)
}
let t0 = Date()
var first: Double? = nil
var reply = ""
do {
    let tool = try RunApp(appName: appName, about: about, command: command, log: log)
    let session = LanguageModelSession(tools: [tool], instructions: system)
    for try await snapshot in session.streamResponse(to: text) {
        if first == nil, !snapshot.content.isEmpty { first = Date().timeIntervalSince(t0) }
        reply = snapshot.content
    }
    emit(["reply": reply, "first_text_s": first ?? NSNull(), "total_s": Date().timeIntervalSince(t0)])
} catch {
    emit(["reply": reply, "first_text_s": first ?? NSNull(), "total_s": Date().timeIntervalSince(t0), "error": "\(error)"])
}
