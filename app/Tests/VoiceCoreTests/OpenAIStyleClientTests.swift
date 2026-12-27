import Foundation
import Testing
@testable import VoiceCore

/// Serves canned responses to URLSession, keyed by path.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responses: [String: (Int, String)] = [:]
    nonisolated(unsafe) static var lastRequest: URLRequest?
    nonisolated(unsafe) static var lastBody: Data?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lastRequest = request
        if let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable { let n = stream.read(&buf, maxLength: buf.count); if n <= 0 { break }; data.append(buf, count: n) }
            Self.lastBody = data
        } else {
            Self.lastBody = request.httpBody
        }
        let (code, body) = Self.responses[request.url!.path] ?? (404, "")
        let resp = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    static func session() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: c)
    }
}

func chunk(_ s: String) -> String {
    #"data: {"choices":[{"index":0,"delta":{"content":"\#(s)"},"finish_reason":null}]}"# + "\n\n"
}

@Suite(.serialized) struct OpenAIStyleClientTests {
    @Test func readsACannedStreamThroughDone() async throws {
        StubProtocol.responses["/v1/chat/completions"] = (200,
            ": keepalive 1/16\n\n" + #"data: {"choices":[{"index":0,"delta":{"role":"assistant"}}]}"# + "\n\n"
            + chunk("Hi") + chunk(" Sam") + chunk("!") + "data: [DONE]\n\n" + chunk(" ignored"))
        let client = OpenAIStyleClient(baseURL: URL(string: "http://stub.local/v1")!, model: "m", token: "tok",
                                       extraBody: ["chat_template_kwargs": ["enable_thinking": false]], session: StubProtocol.session())
        var pieces: [String] = []
        for try await p in client.reply(to: [ChatMessage(.user, "hello")]) { pieces.append(p) }
        #expect(pieces == ["Hi", " Sam", "!"])
        #expect(StubProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
        let body = try JSONSerialization.jsonObject(with: StubProtocol.lastBody ?? Data()) as! [String: Any]
        #expect(body["stream"] as? Bool == true)
        #expect((body["chat_template_kwargs"] as? [String: Bool])?["enable_thinking"] == false)
    }

    @Test func noTokenSendsNoAuthorization() throws {
        let client = OpenAIStyleClient(baseURL: URL(string: "http://127.0.0.1:8080/v1")!, model: "m", token: nil)
        let req = try client.request(for: [ChatMessage(.user, "x")])
        #expect(req.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(req.url?.absoluteString == "http://127.0.0.1:8080/v1/chat/completions")
    }

    @Test func anHTTPErrorThrows() async {
        StubProtocol.responses["/v1/chat/completions"] = (401, #"{"error":{"message":"User not found"}}"#)
        let client = OpenAIStyleClient(baseURL: URL(string: "http://stub.local/v1")!, model: "m", token: "bad", session: StubProtocol.session())
        await #expect(throws: ModelError.self) {
            for try await _ in client.reply(to: [ChatMessage(.user, "x")]) {}
        }
    }

    @Test func parserSkipsCommentsAndEvents() throws {
        var p = ServerSentEvents()
        #expect(try p.feed(": keepalive") == nil)
        #expect(try p.feed("") == nil)
        #expect(try p.feed("event: message") == nil)
        #expect(try p.feed("data: [DONE]") == .done)
    }

    @Test func probeReadsAModelsList() async throws {
        StubProtocol.responses["/v1/models"] = (200, #"{"object":"list","data":[{"id":"a"},{"id":"mlx-community/x"}]}"#)
        #expect(Probe.lists(Data(#"{"data":[{"id":"a"}]}"#.utf8), id: "a"))
        #expect(!Probe.lists(Data(#"{"data":[{"id":"a"}]}"#.utf8), id: "b"))
        #expect(!Probe.lists(Data("not json".utf8), id: "a"))
        let probe = Probe(session: StubProtocol.session(), hasKey: { _ in false })
        let json: [String: Any] = [
            "id": "mlx-community/x", "name": "X", "runtime": "mlx", "where": "mac", "base_url": "http://stub.local/v1", "key": NSNull(),
            "download_gb": 1, "params_b": 1, "first_word_s": 0.2, "tokens_per_s": 1, "quality": 3, "cost_month_usd": 0,
            "notes": "Install and launch: run it. More.",
        ]
        let ready = try JSONDecoder().decode(ModelsFile.Model.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(await probe.state(of: ready) == .ready)
        var missing = json; missing["id"] = "not-there"
        let m2 = try JSONDecoder().decode(ModelsFile.Model.self, from: JSONSerialization.data(withJSONObject: missing))
        #expect(await probe.state(of: m2) == .needsSetup("Install and launch: run it"))
        var hosted = json; hosted["where"] = "hosted"; hosted["key"] = "openrouter"
        let m3 = try JSONDecoder().decode(ModelsFile.Model.self, from: JSONSerialization.data(withJSONObject: hosted))
        #expect(await probe.state(of: m3) == .needsKey)
    }

    /// V13: a Claude row is ready or needs setup by Claude Code's status alone: no key, no server, and never
    /// "ready" just for being hosted.
    @Test func probeOfAClaudeRowFollowsClaudeCodesStatus() async throws {
        let json: [String: Any] = [
            "id": "claude-haiku-5-5", "name": "Claude Haiku", "runtime": "claude-code", "where": "hosted", "base_url": NSNull(),
            "key": NSNull(), "download_gb": 0, "params_b": NSNull(), "first_word_s": 0.66, "tokens_per_s": NSNull(),
            "quality": NSNull(), "cost_month_usd": 0, "notes": "",
        ]
        let m = try JSONDecoder().decode(ModelsFile.Model.self, from: JSONSerialization.data(withJSONObject: json))
        let table: [(ClaudeCodeStatus, RowState)] = [
            (.notFound, .needsSetup("Install Claude Code")),
            (.tooOld, .needsSetup("Update Claude Code")),
            (.signedOut, .needsSetup("Sign in to Claude Code")),
            (.ready, .ready),
        ]
        #expect(table.map(\.0) == ClaudeCodeStatus.allCases)
        for (status, state) in table {
            let probe = Probe(hasKey: { _ in false }, claudeStatus: { status })
            #expect(await probe.state(of: m) == state)
        }
    }

    @Test func probeOfAServerThatIsNotRunningSaysNeedsSetup() async throws {
        // Nothing listens on port 9 (discard); the 0.5 s timeout or a refused connection both read as needs setup.
        let json: [String: Any] = [
            "id": "x", "name": "X", "runtime": "mlx", "where": "mac", "base_url": "http://127.0.0.1:9/v1", "key": NSNull(),
            "download_gb": 1, "params_b": 1, "first_word_s": 0.2, "tokens_per_s": 1, "quality": 3, "cost_month_usd": 0,
            "notes": "Install and launch: start it. More.",
        ]
        let m = try JSONDecoder().decode(ModelsFile.Model.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(await Probe(hasKey: { _ in false }).state(of: m) == .needsSetup("Install and launch: start it"))
    }
}
