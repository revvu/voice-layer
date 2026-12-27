import Foundation

/// A call the model asked for: which tool, and its arguments as the JSON text the model wrote.
public struct ToolCall: Equatable, Sendable {
    public let id: String
    public let name: String
    public let arguments: String

    public init(id: String, name: String, arguments: String) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}

/// One message of a chat: the system prompt, something he said, a reply, or what a tool printed.
/// An assistant message may carry the tool calls it asked for; a tool message names the call it answers.
public struct ChatMessage: Equatable, Sendable {
    public enum Role: String, Sendable { case system, user, assistant, tool }
    public let role: Role
    public let content: String
    public let toolCalls: [ToolCall]
    public let toolCallID: String?

    public init(_ role: Role, _ content: String) {
        self.init(role, content, toolCalls: [], toolCallID: nil)
    }

    public init(_ role: Role, _ content: String, toolCalls: [ToolCall] = [], toolCallID: String? = nil) {
        self.role = role
        self.content = content
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
    }

    /// The assistant asking for calls (with any words it said first).
    public static func calls(_ calls: [ToolCall], said: String = "") -> ChatMessage {
        ChatMessage(.assistant, said, toolCalls: calls)
    }

    /// What a call printed.
    public static func result(of call: ToolCall, _ output: String) -> ChatMessage {
        ChatMessage(.tool, output, toolCallID: call.id)
    }
}

/// A tool the model may call: its name, what it does, and its parameters as a JSON schema. The app's tool also
/// names the app's config file, which only the Claude Code model reads (it hands the file to Voice's tool server).
public struct ToolSpec: Sendable {
    public let name: String
    public let description: String
    public let parameters: [String: any Sendable]
    public let config: URL?

    public init(name: String, description: String, parameters: [String: any Sendable], config: URL? = nil) {
        self.name = name
        self.description = description
        self.parameters = parameters
        self.config = config
    }
}

/// What a model streams: words to speak, a call it asks for, or the records of calls already answered elsewhere
/// (Claude Code's, which its own tool loop sent to Voice's tool server), once per turn at its end.
public enum ModelEvent: Equatable, Sendable {
    case text(String)
    case toolCall(ToolCall)
    case toolRecords([ToolCallRecord])
}

/// Every model the app talks to: given the whole conversation and the tools it may call, it streams the reply
/// as text pieces and tool calls. No tools sends no tools. Cancelling the task that reads the stream cancels
/// the request.
public protocol LanguageModel: Sendable {
    func reply(to messages: [ChatMessage], tools: [ToolSpec]) -> AsyncThrowingStream<ModelEvent, Error>
}

extension LanguageModel {
    /// The reply's words only, with no tools offered.
    public func reply(to messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        let events = reply(to: messages, tools: [])
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await e in events { if case .text(let s) = e { continuation.yield(s) } }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

public struct ModelError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
