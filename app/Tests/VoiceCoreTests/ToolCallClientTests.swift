import Foundation
import Testing
@testable import VoiceCore

func toolChunk(_ index: Int, id: String? = nil, name: String? = nil, arguments: String, finish: String? = nil) -> String {
    var fn: [String: Any] = ["arguments": arguments]
    if let name { fn["name"] = name }
    var tc: [String: Any] = ["index": index, "type": "function", "function": fn]
    if let id { tc["id"] = id }
    let choice: [String: Any] = ["index": 0, "delta": ["tool_calls": [tc]], "finish_reason": finish ?? NSNull()]
    let data = try! JSONSerialization.data(withJSONObject: ["choices": [choice]], options: [.sortedKeys])
    return "data: " + String(data: data, encoding: .utf8)! + "\n\n"
}

let finishToolCalls = #"data: {"choices":[{"index":0,"delta":{},"finish_reason":"tool_calls"}]}"# + "\n\n"

/// The streaming tests share StubProtocol with OpenAIStyleClientTests, so they join its serialized suite.
extension OpenAIStyleClientTests {
    func events(_ body: String, path: String) async throws -> [ModelEvent] {
        StubProtocol.responses["/\(path)/v1/chat/completions"] = (200, body)
        let client = OpenAIStyleClient(baseURL: URL(string: "http://stub.local/\(path)/v1")!, model: "m", token: nil,
                                       session: StubProtocol.session())
        var out: [ModelEvent] = []
        for try await e in client.reply(to: [ChatMessage(.user, "x")], tools: [dateApp.tool]) { out.append(e) }
        return out
    }

    @Test func fragmentsOverTwoChunksAssembleIntoOneCall() async throws {
        let body = chunk("Let me check. ")
            + toolChunk(0, id: "call_9", name: "run_app", arguments: #"{"args": ["#)
            + toolChunk(0, arguments: #""+%A"]}"#)
            + finishToolCalls + "data: [DONE]\n\n"
        let out = try await events(body, path: "fragments")
        #expect(out == [.text("Let me check. "), .toolCall(ToolCall(id: "call_9", name: "run_app", arguments: #"{"args": ["+%A"]}"#))])
    }

    @Test func aWholeCallInOneChunkToo() async throws {
        // mlx_lm.server 0.32.2 sends each call whole, with its index, and ends with finish_reason tool_calls.
        let body = toolChunk(0, id: "abc", name: "run_app", arguments: #"{"args":["+%A"]}"#, finish: "tool_calls")
            + "data: [DONE]\n\n"
        let out = try await events(body, path: "whole")
        #expect(out == [.toolCall(ToolCall(id: "abc", name: "run_app", arguments: #"{"args":["+%A"]}"#))])
    }

    @Test func callsEndAtDoneOrTheStreamsEndWithNoFinishReason() async throws {
        let atDone = try await events(toolChunk(0, name: "run_app", arguments: "{}") + "data: [DONE]\n\n", path: "done")
        #expect(atDone == [.toolCall(ToolCall(id: "call_0", name: "run_app", arguments: "{}"))])
        let atEnd = try await events(toolChunk(1, id: "z", name: "run_app", arguments: "{}"), path: "eof")
        #expect(atEnd == [.toolCall(ToolCall(id: "z", name: "run_app", arguments: "{}"))])
    }

}

@Suite struct ToolCallClientTests {
    @Test func twoCallsKeepTheirOrderByIndex() throws {
        var p = ServerSentEvents()
        _ = try p.feed(toolChunk(1, id: "b", name: "run_app", arguments: "{}").trimmingCharacters(in: .newlines))
        _ = try p.feed(toolChunk(0, id: "a", name: "run_app", arguments: "{}").trimmingCharacters(in: .newlines))
        #expect(p.endCalls().map(\.id) == ["a", "b"])
        #expect(p.endCalls().isEmpty)
    }

    @Test func theSecondRequestCarriesTheCallAndTheToolMessageWithItsID() throws {
        let call = ToolCall(id: "call_9", name: "run_app", arguments: #"{"args":["+%A"]}"#)
        let messages = [ChatMessage(.system, "S"), ChatMessage(.user, "What day is it?"),
                        .calls([call]), .result(of: call, "exit status: 0\nstdout:\nWednesday\n")]
        let client = OpenAIStyleClient(baseURL: URL(string: "http://127.0.0.1:8080/v1")!, model: "m", token: nil)
        let req = try client.request(for: messages, tools: [dateApp.tool])
        let body = try JSONSerialization.jsonObject(with: req.httpBody!) as! [String: Any]
        let msgs = body["messages"] as! [[String: Any]]
        #expect(msgs.count == 4)
        let assistant = msgs[2]
        #expect(assistant["role"] as? String == "assistant")
        let calls = assistant["tool_calls"] as! [[String: Any]]
        #expect(calls.count == 1 && calls[0]["id"] as? String == "call_9" && calls[0]["type"] as? String == "function")
        let fn = calls[0]["function"] as! [String: Any]
        #expect(fn["name"] as? String == "run_app" && fn["arguments"] as? String == #"{"args":["+%A"]}"#)
        #expect(msgs[3]["role"] as? String == "tool")
        #expect(msgs[3]["tool_call_id"] as? String == "call_9")
        #expect(msgs[3]["content"] as? String == "exit status: 0\nstdout:\nWednesday\n")
        let tools = body["tools"] as! [[String: Any]]
        #expect(tools.count == 1 && tools[0]["type"] as? String == "function")
        #expect((tools[0]["function"] as? [String: Any])?["name"] as? String == "run_app")
    }

    @Test func noToolsSendsNoToolsField() throws {
        let client = OpenAIStyleClient(baseURL: URL(string: "http://127.0.0.1:8080/v1")!, model: "m", token: nil)
        let req = try client.request(for: [ChatMessage(.user, "x")], tools: [])
        let body = try JSONSerialization.jsonObject(with: req.httpBody!) as! [String: Any]
        #expect(body["tools"] == nil)
        let plain = try JSONSerialization.jsonObject(with: client.request(for: [ChatMessage(.user, "x")]).httpBody!) as! [String: Any]
        #expect(plain["tools"] == nil)
        #expect((plain["messages"] as! [[String: Any]])[0].keys.sorted() == ["content", "role"])
    }
}
