import Foundation
import Testing
@testable import VoiceCore
@testable import VoiceLink

/// The `voice` command run as an app runs it: a process with its commands on stdin and Voice's lines on stdout,
/// against Voice's own Attach behind a socket on a scratch path. `make test` builds the program first.
/// `voice listen --app NAME` reads start, stop and quit on stdin and prints scratch-ear's lines; `voice status` says
/// whether Voice runs; with Voice not running each command prints one line and fails.
@MainActor
@Suite(.serialized) struct VoiceCommandTests {
    static let program = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../.build/debug/voice-cli").standardizedFileURL

    struct Run {
        var status: Int32
        var out: [String]
        var err: [String]
    }

    /// Runs the command with `stdin` as its input, the socket at `socket`; with `holdInput` the input stays open, as
    /// an app's pipe does, until the command exits.
    nonisolated static func run(_ args: [String], stdin: String = "", holdInput: Bool = false, socket: String) async throws -> Run {
        let p = Process()
        p.executableURL = program
        p.arguments = args
        p.environment = ["VOICE_LAYER_SOCKET": socket]
        let input = Pipe(), output = Pipe(), errors = Pipe()
        p.standardInput = input
        p.standardOutput = output
        p.standardError = errors
        let done = AsyncStream.makeStream(of: Int32.self)
        p.terminationHandler = { done.continuation.yield($0.terminationStatus) }
        // Written before the command runs: one that ends without reading its input (Voice is not running) may be gone
        // by the time the test writes, and a write to a pipe nobody reads kills the test process with SIGPIPE. Every
        // input here fits the pipe's buffer.
        try input.fileHandleForWriting.write(contentsOf: Data(stdin.utf8))
        if !holdInput { try input.fileHandleForWriting.close() }
        try p.run()
        // Read while it runs, on threads of their own: output past the pipe's buffer would otherwise hold the
        // command up before it exits, and a blocking read would hold a thread the other tests' tasks need.
        func lines(_ pipe: Pipe) -> AsyncStream<[String]> {
            let handle = pipe.fileHandleForReading
            let read = AsyncStream.makeStream(of: [String].self)
            Thread {
                read.continuation.yield(String(decoding: handle.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").map(String.init))
                read.continuation.finish()
            }.start()
            return read.stream
        }
        func all(_ s: AsyncStream<[String]>) async -> [String] { for await l in s { return l }; return [] }
        let out = lines(output), err = lines(errors)
        var it = done.stream.makeAsyncIterator()
        let status = await it.next() ?? -1
        if holdInput { try input.fileHandleForWriting.close() }
        return Run(status: status, out: await all(out), err: await all(err))
    }

    /// Voice's Attach, with the stand-in taker of AttachTests, served on a scratch socket.
    func serve() throws -> (Attach, AttachTests.FakeTaker, LinkServer, String) {
        let taker = AttachTests.FakeTaker()
        let attach = Attach(taker: taker)
        attach.log = { _ in }
        attach.microphone = { "allowed" }
        let path = "/tmp/vl-\(UUID().uuidString.prefix(8)).sock"
        let server = LinkServer(path: path)
        try server.start { conn in Task { @MainActor in attach.serve(conn) } }
        return (attach, taker, server, path)
    }

    @Test func listenPrintsScratchEarsLinesAndExitsAfterQuit() async throws {
        let (_, taker, server, path) = try serve()
        defer { server.stop() }
        let r = try await Self.run(["listen", "--app", "Kestrel"], stdin: "start\nstop\nquit\n", socket: path)
        #expect(r.status == 0)
        #expect(r.err.isEmpty)
        let events = r.out.map { VoiceLink.object($0)?["event"] as? String ?? "update" }
        #expect(events == ["ready", "start", "update"])
        #expect(r.out.dropFirst(2).first.flatMap(VoiceLink.object)?["confirmed"] as? String == taker.heard.text)
    }

    /// `--live --boost FILE` opens a live listen boosting the file's words; its words arrive while the take records.
    @Test func liveWithBoostSendsTheFilesWordsAndPrintsLiveLines() async throws {
        let (attach, taker, server, path) = try serve()
        defer { server.stop() }
        let live = AttachLiveTests.FakeLive()
        attach.live = live
        let words = FileManager.default.temporaryDirectory.appendingPathComponent("boost-\(UUID().uuidString).txt")
        try "A\nB\n\npoint\n".write(to: words, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: words) }
        taker.recorded = [Float](repeating: 0.01, count: 1600)
        let r = try await Self.run(["listen", "--app", "Scratch", "--live", "--boost", words.path], stdin: "start\nstop\nquit\n", socket: path)
        #expect(r.status == 0)
        #expect(r.err.isEmpty)
        #expect(VoiceLink.object(r.out.first ?? "")?["live"] as? Bool == true)
        #expect(live.begun == [["A", "B", "point"]])
        let final = try #require(r.out.last.flatMap(VoiceLink.object))
        #expect(final["final"] as? Bool == true)
        #expect(final["confirmed"] as? String == "Let's make points A, B")
    }

    @Test func boostWithoutLiveIsAUsageMistake() async throws {
        let r = try await Self.run(["listen", "--app", "Scratch", "--boost", "/dev/null"], socket: "/tmp/none.sock")
        #expect(r.status == 2)
        #expect(r.err.first == "voice: --boost needs --live")
    }

    @Test func toggleLinesStartAndSendATake() async throws {
        let (_, _, server, path) = try serve()
        defer { server.stop() }
        let r = try await Self.run(["listen", "--app", "Kestrel"], stdin: "toggle\ntoggle\n", socket: path)
        #expect(r.status == 0)
        #expect(r.out.map { VoiceLink.object($0)?["event"] as? String ?? "update" } == ["ready", "start", "update"])
    }

    /// Closing stdin is quit: the open take still sends its final line.
    @Test func theEndOfInputIsQuit() async throws {
        let (_, _, server, path) = try serve()
        defer { server.stop() }
        let r = try await Self.run(["listen", "--app", "Kestrel"], stdin: "start\n", socket: path)
        #expect(r.status == 0)
        #expect(r.out.last.flatMap { VoiceLink.object($0)?["final"] as? Bool } == true)
    }

    @Test func statusSaysVoiceRunsAndTheMicrophoneIsAllowed() async throws {
        let (_, _, server, path) = try serve()
        defer { server.stop() }
        let r = try await Self.run(["status"], socket: path)
        #expect(r.status == 0)
        #expect(r.out == ["Voice is running; the microphone is allowed."])
    }

    @Test func withVoiceNotRunningEachCommandPrintsOneLineAndFails() async throws {
        let path = "/tmp/vl-\(UUID().uuidString.prefix(8)).sock"
        for args in [["listen", "--app", "Kestrel"], ["say", "Hello."], ["status"]] {
            let r = try await Self.run(args, stdin: "start\n", socket: path)
            #expect(r.status == 3)
            #expect(r.out.isEmpty)
            #expect(r.err == ["voice: Voice is not running (nothing at \(path))."])
        }
    }

    @Test func aUsageMistakeSaysHowToUseIt() async throws {
        let r = try await Self.run(["listen"], socket: "/tmp/none.sock")
        #expect(r.status == 2)
        #expect(r.err.first == "voice: listen needs --app NAME, the name Voice shows while it listens")
    }

    /// A stand-in Voice that sends `lines` to each listen, then, once the command sends `after` when it is given,
    /// sends `then`, then closes the connection.
    func scripted(_ lines: [String], after: VoiceLink.Op? = nil, then: [String] = []) throws -> (LinkServer, String) {
        let path = "/tmp/vl-\(UUID().uuidString.prefix(8)).sock"
        let server = LinkServer(path: path)
        try server.start { conn in
            Task {
                for l in lines { conn.send(l) }
                if let after {
                    for await l in conn.lines(limit: LinkConnection.requestLimit)
                    where VoiceLink.object(l)?["op"] as? String == after.rawValue { break }
                }
                for l in then { conn.send(l) }
                conn.close()
            }
        }
        return (server, path)
    }

    /// Voice going away with a take open loses its final line: the command says so and fails, never exiting 0 as
    /// if the take had ended, while the app's input is still open and no quit was sent.
    @Test func voiceClosingMidTakeFailsWithTheReason() async throws {
        let (server, path) = try scripted([#"{"event":"ready","app":"Kestrel"}"#, #"{"event":"start"}"#], after: .start)
        defer { server.stop() }
        let r = try await Self.run(["listen", "--app", "Kestrel"], stdin: "start\n", holdInput: true, socket: path)
        #expect(r.status == 1)
        #expect(r.err == ["voice: Voice closed the connection before the take's final line"])
    }

    /// A take whose speech to text failed ends with Voice's error line in place of its final line; the listen then
    /// ends cleanly after quit, its error printed with the rest.
    @Test func aTakeEndedByAnErrorLineIsNoLostFinalLine() async throws {
        let failed = VoiceLink.Event.error("speech to text: the model did not load")
        let (server, path) = try scripted([#"{"event":"ready","app":"Kestrel"}"#, #"{"event":"start"}"#, failed], after: .quit)
        defer { server.stop() }
        let r = try await Self.run(["listen", "--app", "Kestrel"], stdin: "start\nstop\nquit\n", socket: path)
        #expect(r.status == 0)
        #expect(r.err.isEmpty)
        #expect(r.out.last == failed)
    }

    /// A final line far longer than any request (300 KB of words) still reaches the app whole.
    @Test func aLongFinalLineArrivesWhole() async throws {
        let text = String(repeating: "milk eggs ", count: 30_000)
        let final = VoiceLink.update(t: 1, confirmed: text, words: [], final: true)
        let (server, path) = try scripted([#"{"event":"ready","app":"Kestrel"}"#, #"{"event":"start"}"#, final], after: .quit)
        defer { server.stop() }
        let r = try await Self.run(["listen", "--app", "Kestrel"], stdin: "start\nstop\nquit\n", socket: path)
        #expect(r.status == 0)
        #expect(r.err.isEmpty)
        #expect(VoiceLink.object(r.out.last ?? "")?["confirmed"] as? String == text)
    }

    /// Input that ends at once is quit, but Voice closing before it answered ready is a lost listen, not a clean
    /// one.
    @Test func voiceClosingBeforeReadyFails() async throws {
        let (server, path) = try scripted([])
        defer { server.stop() }
        let r = try await Self.run(["listen", "--app", "Kestrel"], socket: path)
        #expect(r.status == 1)
        #expect(r.err == ["voice: Voice closed the connection before the listen was ready"])
    }

    /// A start Voice never answered, neither with a take's start nor a refusal, is a lost request.
    @Test func voiceClosingBeforeAnsweringStartFails() async throws {
        let (server, path) = try scripted([#"{"event":"ready","app":"Kestrel"}"#], after: .start)
        defer { server.stop() }
        let r = try await Self.run(["listen", "--app", "Kestrel"], stdin: "start\n", socket: path)
        #expect(r.status == 1)
        #expect(r.err == ["voice: Voice closed the connection before answering start"])
    }

    /// A start Voice refused is an answer: the refusal goes to stdout and the listen ends cleanly after quit.
    @Test func aRefusedStartIsAnAnswer() async throws {
        let refused = VoiceLink.Event.error("Heron holds the microphone")
        let (server, path) = try scripted([#"{"event":"ready","app":"Kestrel"}"#, refused], after: .quit)
        defer { server.stop() }
        let r = try await Self.run(["listen", "--app", "Kestrel"], stdin: "start\n", socket: path)
        #expect(r.status == 0)
        #expect(r.err.isEmpty)
        #expect(r.out.last == refused)
    }

    /// A line from Voice past the 16 MiB answer limit cuts the connection; the command fails with that reason even
    /// though every command it sent was answered first.
    @Test func aCutLineFailsAfterQuit() async throws {
        let path = "/tmp/vl-\(UUID().uuidString.prefix(8)).sock"
        let server = LinkServer(path: path)
        // Written straight to the socket: `send` cuts off a reader that leaves a megabyte waiting, which a line
        // this long always does.
        try server.start { conn in
            Task {
                conn.send(#"{"event":"ready","app":"Kestrel"}"#)
                for await l in conn.lines(limit: LinkConnection.requestLimit) where VoiceLink.object(l)?["op"] as? String == "quit" { break }
                Thread {
                    let long = Array(String(repeating: "a", count: LinkConnection.responseLimit + 1).utf8)
                    var sent = 0
                    while sent < long.count {
                        let n = long[sent...].withUnsafeBytes { LinkConnection.write(conn.fd, $0) }
                        guard n > 0 else { break }
                        sent += n
                    }
                    conn.close()
                }.start()
            }
        }
        defer { server.stop() }
        let r = try await Self.run(["listen", "--app", "Kestrel"], socket: path)
        #expect(r.status == 1)
        #expect(r.err == ["voice: a line from Voice passed \(LinkConnection.responseLimit) bytes; the connection was cut"])
    }
}
