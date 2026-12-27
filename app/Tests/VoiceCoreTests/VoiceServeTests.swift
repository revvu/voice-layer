import Foundation
import Testing
import VoiceTestSupport

/// voice-serve run as the server runs it: a process answering HTTP on a loopback port the system picks, its apps folder
/// empty, so a turn is answered with the "no file" sentence and no model is asked. `make test` builds the program first.
final class ServeProgram {
    static let program = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../.build/debug/voice-serve").standardizedFileURL

    struct Reply { var status: Int; var json: [String: String] }

    let process = Process()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("voice-serve-\(UUID().uuidString)")
    private let errors = Pipe()
    private(set) var base = URL(string: "http://127.0.0.1")!

    init() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        process.executableURL = Self.program
        process.arguments = ["--port", "0", "--model", "claude-haiku-5-5", "--apps-folder", folder.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        try process.run()
        // A program that never starts listening is ended, which ends its output and so the loop below.
        let guardTask = Task { [process] in
            try await Task.sleep(for: .seconds(hangGuard))
            process.terminate()
        }
        defer { guardTask.cancel() }
        for try await line in errors.fileHandleForReading.bytes.lines {
            // Hummingbird's own line, the one place the picked port is written.
            if let port = line.firstMatch(of: #/listening on 127\.0\.0\.1:(\d+)/#)?.1 {
                base = URL(string: "http://127.0.0.1:\(port)")!
                return
            }
        }
        throw CocoaError(.executableLoad)
    }

    deinit {
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at: folder)
    }

    func send(_ words: String, headers: [String: String] = [:]) async throws -> Reply {
        var request = URLRequest(url: base.appendingPathComponent("apps/com.example.List/turns"))
        request.httpMethod = "POST"
        request.setValue("text/plain", forHTTPHeaderField: "Content-Type")
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.httpBody = Data(words.utf8)
        return try await reply(request)
    }

    func sentence(_ turn: String, _ n: Int) async throws -> Reply {
        try await reply(URLRequest(url: base.appendingPathComponent("turns/\(turn)/sentences/\(n)")))
    }

    private func reply(_ request: URLRequest) async throws -> Reply {
        let (data, response) = try await URLSession.shared.data(for: request)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        return Reply(status: (response as? HTTPURLResponse)?.statusCode ?? 0, json: object.compactMapValues { $0 as? String })
    }
}

/// Intent (a gap found in the running service): voice-serve refuses turns another website's page sends, and
/// still takes those of curl and Shortcuts.
@Suite struct VoiceServeTests {
    @Test func aTurnSentByAWebPageIsRefusedAndStartsNothing() async throws {
        let serve = try await ServeProgram()
        let kept = try #require(try await serve.send("Hello.").json["turn"])
        let pages: [[String: String]] = [
            ["Origin": "https://example.com", "Sec-Fetch-Site": "cross-site"],
            ["Origin": "https://example.com"],
            ["Origin": "null"],
            ["Sec-Fetch-Site": "cross-site"],
            ["Sec-Fetch-Site": "same-site"],
        ]
        for headers in pages {
            let refused = try await serve.send("Clear my day.", headers: headers)
            #expect(refused.status == 403, "\(headers)")
            #expect(refused.json["turn"] == nil, "\(headers)")
        }
        // A new turn replaces the last one, so the first still being kept shows that none was started.
        #expect(try await serve.sentence(kept, 0).status == 200)
    }

    @Test(arguments: [[:], ["Sec-Fetch-Site": "none"]] as [[String: String]])
    func aTurnNoWebPageSentIsAnswered(headers: [String: String]) async throws {
        let serve = try await ServeProgram()
        let sent = try await serve.send("What's on today?", headers: headers)
        #expect(sent.status == 200)
        let turn = try #require(sent.json["turn"])
        #expect(try await serve.sentence(turn, 0).json["sentence"] == "No Voice Layer file for com.example.List on the server.")
    }
}
