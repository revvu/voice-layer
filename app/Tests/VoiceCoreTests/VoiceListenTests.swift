import Foundation
import Testing
@testable import VoiceCore
import VoiceLayerKit
import VoiceLink

/// VoiceListen, the listen an app embeds to draw the waveform in its own theme, against Voice's own Attach or a
/// stand-in Voice on a scratch socket.
@MainActor
@Suite(.serialized) struct VoiceListenTests {
    func path() -> String { "/tmp/vl-\(UUID().uuidString.prefix(8)).sock" }

    /// An app that drops its listen mid-take closes the connection, so Voice ends the take instead of keeping the
    /// microphone open for nobody.
    @Test func droppingTheListenMidTakeEndsTheTake() async throws {
        let taker = AttachTests.FakeTaker()
        let attach = Attach(taker: taker)
        attach.log = { _ in }
        let p = path()
        let server = LinkServer(path: p)
        try server.start { conn in Task { @MainActor in attach.serve(conn) } }
        defer { server.stop() }
        var listen: VoiceListen? = VoiceListen(app: "Kestrel")
        try listen?.open(path: p)
        await until { listen?.state == .ready }
        listen?.start()
        await until { attach.take == .recording }
        #expect(attach.take == .recording)
        listen = nil
        await until { attach.take == .idle }
        #expect(attach.take == .idle)
        #expect(taker.cancels == 1)
        #expect(!attach.holds)
    }

    /// Connections the stand-in keeps open, so they are not closed when its handler returns.
    final class Kept: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [LinkConnection] = []
        func add(_ c: LinkConnection) { lock.withLock { all.append(c) } }
    }
    let kept = Kept()

    /// A stand-in Voice that sends `lines` to the listen, then closes the connection unless `stayOpen`.
    func scripted(_ lines: [String], stayOpen: Bool = false) throws -> (LinkServer, String) {
        let p = path()
        let server = LinkServer(path: p)
        try server.start { [kept] conn in
            for l in lines { conn.send(l) }
            if stayOpen { kept.add(conn) } else { conn.close() }
        }
        return (server, p)
    }

    /// Voice going away mid-take leaves the take without its final line: `error` says so and the listen is closed.
    @Test func voiceClosingMidTakeSetsTheError() async throws {
        let (server, p) = try scripted([#"{"event":"ready","app":"Kestrel"}"#, #"{"event":"start"}"#])
        defer { server.stop() }
        let listen = VoiceListen(app: "Kestrel")
        try listen.open(path: p)
        await until { listen.state == .closed && listen.error != nil }
        #expect(listen.state == .closed)
        #expect(listen.error == "Voice closed the connection before the take's final line")
        #expect(listen.levels.isEmpty)
    }

    /// `keep` below one still keeps the newest level, so the waveform has something to draw.
    @Test func keepBelowOneKeepsTheNewestLevel() async throws {
        let (server, p) = try scripted([
            #"{"event":"ready","app":"Kestrel"}"#, #"{"event":"start"}"#,
            VoiceLink.Event.level(t: 0.05, level: 0.25), VoiceLink.Event.level(t: 0.1, level: 0.75),
        ], stayOpen: true)
        defer { server.stop() }
        let listen = VoiceListen(app: "Kestrel")
        listen.keep = -3
        try listen.open(path: p)
        await until { listen.levels.last == 0.75 }
        #expect(listen.levels == [0.75])
        #expect(listen.state == .recording)
        listen.quit()
    }

    /// A take whose speech to text failed ends with Voice's error line, even when the take's start line came after
    /// a quick stop: the error stays the speech to text one when Voice then closes, not a lost final line.
    @Test func aTakeEndedByAnErrorKeepsItsError() async throws {
        let failed = "speech to text: the model did not load"
        let (server, p) = try scripted([
            #"{"event":"ready","app":"Kestrel"}"#, #"{"event":"start"}"#, VoiceLink.Event.level(t: 0.05, level: 0.5),
            VoiceLink.Event.error(failed),
        ])
        defer { server.stop() }
        let listen = VoiceListen(app: "Kestrel")
        try listen.open(path: p)
        await until { listen.state == .closed && listen.error != nil }
        #expect(listen.error == failed)
        #expect(listen.levels.isEmpty)
    }

    /// quit with a take recording waits for its final line, which reaches onFinal before the listen closes.
    @Test func quitMidTakeDeliversTheFinalLine() async throws {
        let taker = AttachTests.FakeTaker()
        let attach = Attach(taker: taker)
        attach.log = { _ in }
        let p = path()
        let server = LinkServer(path: p)
        try server.start { conn in Task { @MainActor in attach.serve(conn) } }
        defer { server.stop() }
        let listen = VoiceListen(app: "Kestrel")
        var finals: [String] = []
        listen.onFinal = { text, _ in finals.append(text) }
        try listen.open(path: p)
        await until { listen.state == .ready }
        listen.start()
        await until { listen.state == .recording }
        listen.quit()
        #expect(listen.state == .writing)
        await until { listen.state == .closed }
        #expect(finals == [taker.heard.text])
        #expect(listen.error == nil)
    }
}
