import Darwin
import Foundation
import Testing
@testable import VoiceCore
@testable import VoiceLink
import VoiceTestSupport

/// The attach link's lines and socket (docs/voice-layer-apps.md, "Attach an app"): the goal of the attach part puts
/// the socket at ~/Library/Application Support/voice-layer/voice.sock, mode 0600, one JSON object per line, and has
/// `voice listen` print scratch-ear's lines.
@Suite struct LinkTests {
    func scratchFolder() throws -> URL {
        // Short: a unix socket's path is at most 103 bytes.
        let dir = URL(fileURLWithPath: "/tmp/vl-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func mode(_ path: String) -> mode_t {
        var st = stat()
        stat(path, &st)
        return st.st_mode & 0o777
    }

    // MARK: - Lines

    /// scratch-ear's update line, key for key and in its number format:
    /// {"t":1.234,"confirmed":"…","volatile":"","words":[{"w":"…","start":0.240,"end":0.480}],"final":true}.
    @Test func theFinalLineIsScratchEarsUpdateLine() {
        let line = VoiceLink.update(t: 1.2345, confirmed: "Put \"A\" here", words: [.init(w: "Put", start: 0.24, end: 0.48)], final: true)
        #expect(line == #"{"t":1.234,"confirmed":"Put \"A\" here","volatile":"","words":[{"w":"Put","start":0.240,"end":0.480}],"final":true}"#)
        #expect(VoiceLink.Event.endOfSpeech(t: 2.9) == #"{"event":"end_of_speech","t":2.900}"#)
        #expect(VoiceLink.Event.started() == #"{"event":"start"}"#)
    }

    @Test func requestsReadBackAndBadOnesSayWhy() {
        let listen = VoiceLink.Request(.listen, app: "Kestrel", levels: true)
        #expect(VoiceLink.Request.parse(listen.line) == .success(listen))
        #expect(VoiceLink.Request.parse(#"{"op":"say","text":"Hi."}"#) == .success(.init(.say, text: "Hi.")))
        #expect(VoiceLink.Request.parse("start") == .failure(LinkError("not a JSON object: start")))
        #expect(VoiceLink.Request.parse(#"{"app":"x"}"#) == .failure(LinkError("op: missing")))
        #expect(VoiceLink.Request.parse(#"{"op":"press"}"#)
                == .failure(LinkError("op: press is not one of status, say, listen, start, stop, toggle, quit")))
        #expect(VoiceLink.Request.parse(#"{"op":"listen","app":3}"#) == .failure(LinkError("app: must be a string")))
        // Only JSON true asks for levels; the number 1 does not.
        #expect(VoiceLink.Request.parse(#"{"op":"listen","app":"x","levels":1}"#) == .success(.init(.listen, app: "x")))
    }

    @Test func theSocketPathIsTheDefaultUnlessTheVariableSetsOne() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(VoiceLink.socketPath(environment: [:]) == home + "/Library/Application Support/voice-layer/voice.sock")
        #expect(VoiceLink.socketPath(environment: ["VOICE_LAYER_SOCKET": ""]) == home + "/Library/Application Support/voice-layer/voice.sock")
        #expect(VoiceLink.socketPath(environment: ["VOICE_LAYER_SOCKET": "/tmp/x.sock"]) == "/tmp/x.sock")
    }

    // MARK: - The socket

    @Test func theSocketIsOnlyThisUsersAndLinesCrossIt() async throws {
        let dir = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = dir.appendingPathComponent("voice-layer")
        let path = folder.appendingPathComponent("voice.sock").path
        let server = LinkServer(path: path)
        try server.start { conn in
            Task {
                for await line in conn.lines() { conn.send("got " + line) }
                conn.close()
            }
        }
        defer { server.stop() }
        #expect(mode(path) == 0o600)
        #expect(mode(folder.path) == 0o700)
        let client = try LinkConnection.connect(path: path)
        client.send(#"{"op":"status"}"#)
        var it = client.lines().makeAsyncIterator()
        #expect(await it.next() == #"got {"op":"status"}"#)
        client.close()
    }

    @Test func aLiveSocketIsNeverTakenAndAStaleOneIsReplaced() throws {
        let dir = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("voice.sock").path
        let first = LinkServer(path: path)
        try first.start { $0.close() }
        #expect(throws: LinkError("another Voice already answers at \(path)")) { try LinkServer(path: path).start { _ in } }
        #expect(FileManager.default.fileExists(atPath: path))
        // A socket file nothing answers on, as a Voice that crashed leaves.
        first.stop()
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = try LinkServer.address(path)
        _ = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        close(fd)
        #expect(FileManager.default.fileExists(atPath: path))
        let second = LinkServer(path: path)
        try second.start { $0.close() }
        #expect(mode(path) == 0o600)
        #expect((try? LinkConnection.connect(path: path)) != nil)
        second.stop()
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test func nothingAtThePathIsNotRunning() throws {
        let path = try scratchFolder().appendingPathComponent("voice.sock").path
        #expect(throws: LinkError(VoiceLink.notRunning(path: path))) { try LinkConnection.connect(path: path) }
    }

    // MARK: - What the server leaves alone, and how much it takes

    /// Only this user's dead socket is replaced: a file at the path is refused and kept as it was.
    @Test func somethingThatIsNotASocketIsRefusedAndKept() throws {
        let dir = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("voice.sock").path
        try "notes".write(toFile: path, atomically: true, encoding: .utf8)
        let server = LinkServer(path: path)
        #expect(throws: LinkError("cannot serve at \(path): something that is not a socket is there; move it away")) {
            try server.start { $0.close() }
        }
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "notes")
    }

    /// A socket Voice cannot probe (here one it may not write to) may still be live: it is refused and kept, never
    /// taken for a stale one.
    @Test func aSocketThatCannotBeProbedIsRefusedAndKept() throws {
        let dir = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("voice.sock").path
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = try LinkServer.address(path)
        _ = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        close(fd)
        chmod(path, 0)
        var before = stat()
        lstat(path, &before)
        #expect(throws: LinkError("cannot serve at \(path): cannot tell whether Voice answers there (cannot reach Voice at \(path): Permission denied)")) {
            try LinkServer(path: path).start { $0.close() }
        }
        var after = stat()
        #expect(lstat(path, &after) == 0)
        #expect(after.st_ino == before.st_ino)
    }

    /// A client sending lines faster than Voice reads them is cut off once more than the backlog wait unread.
    @Test func linesPastTheBacklogCutTheConnection() async throws {
        let dir = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("voice.sock").path
        let server = LinkServer(path: path)
        let serverEnd = AsyncStream.makeStream(of: LinkConnection.End?.self)
        try server.start { conn in
            let lines = conn.lines(limit: LinkConnection.requestLimit, backlog: 4)
            Task {
                // Busy, as Voice is with an earlier request: no line is taken until the connection is cut.
                await until { conn.end != nil }
                serverEnd.continuation.yield(conn.end)
                withExtendedLifetime(lines) {}
            }
        }
        defer { server.stop() }
        let client = try LinkConnection.connect(path: path)
        for i in 0..<20 { client.send("line \(i)") }
        var ends = serverEnd.stream.makeAsyncIterator()
        #expect(await ends.next() == .backlog(4))
    }

    /// The other end closing before this end first writes is an ordinary end of the connection, for the voice command
    /// and for Voice alike: the reader sees it closed, and the write kills nothing (broken, this ends the test process
    /// with SIGPIPE).
    @Test func aSendToAnEndThatClosedFirstOnlyEndsTheConnection() async throws {
        var ends: [Int32] = [0, 0]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        close(ends[1])
        let conn = LinkConnection(fd: ends[0])
        conn.send(#"{"op":"status"}"#)
        conn.writer.sync {}  // the queued write has run
        for await line in conn.lines() { Issue.record("a closed connection sent \(line)") }
        #expect(conn.end == .closed)
    }

    /// A stopped server's thread ends and its socket goes: the path is free for the next start at once, and a server
    /// that stops answers nobody.
    @Test func aStoppedServerFreesThePathAtOnce() throws {
        let dir = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("voice.sock").path
        for _ in 0..<20 {
            let server = LinkServer(path: path)
            try server.start { $0.close() }
            #expect((try? LinkConnection.connect(path: path)) != nil)
            server.stop()
            #expect(!FileManager.default.fileExists(atPath: path))
            #expect(throws: LinkError(VoiceLink.notRunning(path: path))) { try LinkConnection.connect(path: path) }
            let end = Date().addingTimeInterval(hangGuard)
            while server.accepting && Date() < end { usleep(1000) }
            #expect(!server.accepting)
        }
    }

    /// A request line longer than 64 KB ends its connection, as a client gone wrong; a client reads a line of a few
    /// hundred KB, a long take's final line, whole.
    @Test func requestsAreCutAt64KBAndAnswersAreNot() async throws {
        let dir = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("voice.sock").path
        let server = LinkServer(path: path)
        let serverEnd = AsyncStream.makeStream(of: LinkConnection.End?.self)
        let long = String(repeating: "w", count: 300_000)
        try server.start { conn in
            Task {
                conn.send(long)
                for await _ in conn.lines(limit: LinkConnection.requestLimit) {}
                serverEnd.continuation.yield(conn.end)
            }
        }
        defer { server.stop() }
        // A server that never cuts the line would never end the stream: nil after the guard says so.
        Task {
            try? await Task.sleep(for: .seconds(hangGuard))
            serverEnd.continuation.yield(nil)
        }
        let client = try LinkConnection.connect(path: path)
        var it = client.lines().makeAsyncIterator()
        #expect(await it.next()?.count == 300_000)
        client.send(String(repeating: "x", count: 70_000))
        var ends = serverEnd.stream.makeAsyncIterator()
        #expect(await ends.next() == .tooLong(65536))
    }

    /// Sending never waits on the other end: lines for a client that stopped reading are queued off the caller's
    /// thread, and past a megabyte waiting the client is cut off.
    @Test func aClientThatStopsReadingNeverHoldsUpTheSender() async throws {
        let dir = try scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("voice.sock").path
        let server = LinkServer(path: path)
        let elapsed = AsyncStream.makeStream(of: Double.self)
        try server.start { conn in
            let t0 = Date()
            let line = String(repeating: "l", count: 1000)
            for _ in 0..<3000 { conn.send(line) }
            elapsed.continuation.yield(Date().timeIntervalSince(t0))
        }
        defer { server.stop() }
        let client = try LinkConnection.connect(path: path)
        var it = elapsed.stream.makeAsyncIterator()
        let took = try #require(await it.next())
        // A send that waited for the client would wait out a write's timeout.
        #expect(took < Double(LinkConnection.writeTimeout) / 2, "3 MB of sends took \(took) s")
        // Reading now gets what was written before the cut, then the end, well short of the 3 MB sent.
        var got = 0
        for await _ in client.lines() { got += 1 }
        #expect(got < 3000)
    }
}
