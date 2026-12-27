import Foundation

// What this is for: streaming a chat reply, and the tool calls it asks for, from any server that speaks OpenAI's
// chat/completions protocol (mlx_lm.server, llama-server and Ollama on the Mac; OpenRouter, Groq, Cerebras and
// Gemini hosted).
// Why no library: MacPaw/OpenAI (MIT), the mature Swift client, builds a typed ChatQuery with a fixed set
// of fields and no way to add others, and the local servers need `chat_template_kwargs` to keep a model's
// thinking off (without it Qwen 3.5 thinks aloud before its first word). Re-checked Dec 2, 2026, for tool calls:
// MacPaw/OpenAI 0.6.1 and SwiftOpenAI 4.6.3 both stream tool calls, but neither's request type
// (ChatQuery, ChatCompletionParameters) takes an arbitrary extra field, so neither can send
// `chat_template_kwargs`. The protocol itself is small: POST JSON, read `data:` lines until `[DONE]`,
// joining each tool call's argument fragments by index. Frozen by OpenAIStyleClientTests.

/// One client for every OpenAI-style server, pointed at a row's base URL.
public struct OpenAIStyleClient: LanguageModel {
    public let baseURL: URL
    public let model: String
    /// The bearer token, read from the Keychain by the caller; nil for a local server.
    public let token: String?
    /// Extra top-level fields for this request (for example chat_template_kwargs).
    public let extraBody: [String: any Sendable]
    let session: URLSession

    public init(baseURL: URL, model: String, token: String?, extraBody: [String: any Sendable] = [:], session: URLSession = .shared) {
        self.baseURL = baseURL
        self.model = model
        self.token = token
        self.extraBody = extraBody
        self.session = session
    }

    public func request(for messages: [ChatMessage], tools: [ToolSpec] = []) throws -> URLRequest {
        var req = URLRequest(url: baseURL.appendingPathComponent("chat/completions"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        var body: [String: Any] = [
            "model": model,
            "stream": true,
            "max_tokens": 300,
            "messages": messages.map(Self.json),
        ]
        // No tools sends no tools field, so a conversation with no attached app is exactly today's request.
        if !tools.isEmpty {
            body["tools"] = tools.map { t in
                ["type": "function", "function": ["name": t.name, "description": t.description, "parameters": t.parameters]]
            }
        }
        for (k, v) in extraBody { body[k] = v }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = 30
        return req
    }

    /// A message in OpenAI's format: an assistant's calls under tool_calls, a tool's output with its call's id.
    static func json(_ m: ChatMessage) -> [String: Any] {
        var out: [String: Any] = ["role": m.role.rawValue, "content": m.content]
        if !m.toolCalls.isEmpty {
            out["tool_calls"] = m.toolCalls.map { c in
                ["id": c.id, "type": "function", "function": ["name": c.name, "arguments": c.arguments]] as [String: Any]
            }
        }
        if let id = m.toolCallID { out["tool_call_id"] = id }
        return out
    }

    public func reply(to messages: [ChatMessage], tools: [ToolSpec]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let req = try request(for: messages, tools: tools)
                    let (bytes, response) = try await session.bytes(for: req)
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        var text = ""
                        for try await line in bytes.lines { text += line; if text.count > 500 { break } }
                        throw ModelError("HTTP \(http.statusCode): \(text.prefix(300))")
                    }
                    var parser = ServerSentEvents()
                    func calls(_ cs: [ToolCall]) { for c in cs { continuation.yield(.toolCall(c)) } }
                    for try await line in bytes.lines {
                        switch try parser.feed(line) {
                        case .piece(let s): continuation.yield(.text(s))
                        case .toolCalls(let cs): calls(cs)
                        case .done: calls(parser.endCalls()); continuation.finish(); return
                        case .none: break
                        }
                    }
                    calls(parser.endCalls())
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Reads chat/completions stream lines: `data: {json}` carries a delta, `data: [DONE]` ends it,
/// and anything else (blank lines, `: keepalive` comments, `event:` lines) is skipped.
/// A delta's tool_calls arrive as fragments keyed by index (hosted servers split a call's arguments over many
/// chunks; mlx_lm.server sends each call whole); they are joined, and handed over whole when the choice ends with
/// finish_reason "tool_calls", or at `[DONE]` or the end of the stream through endCalls().
public struct ServerSentEvents {
    public enum Event: Equatable { case piece(String), toolCalls([ToolCall]), done }

    private struct Partial { var id = "", name = "", arguments = "" }
    private var partial: [Int: Partial] = [:]

    public init() {}

    public mutating func feed(_ line: String) throws -> Event? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return .done }
        guard let data = payload.data(using: .utf8),
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let err = obj["error"] {
            throw ModelError("\(err)")
        }
        guard let choices = obj["choices"] as? [[String: Any]], let first = choices.first else { return nil }
        let delta = first["delta"] as? [String: Any] ?? [:]
        for (n, tc) in (delta["tool_calls"] as? [[String: Any]] ?? []).enumerated() {
            let index = tc["index"] as? Int ?? n
            var p = partial[index] ?? Partial()
            if let id = tc["id"] as? String, !id.isEmpty { p.id = id }
            if let f = tc["function"] as? [String: Any] {
                p.name += f["name"] as? String ?? ""
                p.arguments += f["arguments"] as? String ?? ""
            }
            partial[index] = p
        }
        if let content = delta["content"] as? String, !content.isEmpty { return .piece(content) }
        if first["finish_reason"] as? String == "tool_calls", !partial.isEmpty { return .toolCalls(endCalls()) }
        return nil
    }

    /// The calls joined so far, in index order, and forgets them. A call with no id gets one from its index.
    public mutating func endCalls() -> [ToolCall] {
        defer { partial = [:] }
        return partial.sorted { $0.key < $1.key }.map { index, p in
            ToolCall(id: p.id.isEmpty ? "call_\(index)" : p.id, name: p.name, arguments: p.arguments)
        }
    }
}
