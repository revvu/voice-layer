import Foundation
import FoundationModels

/// Apple's on-device model through FoundationModels: the system prompt as instructions,
/// the earlier turns as the session's transcript, the reply streamed.
/// It takes no tools yet: FoundationModels runs a tool itself, inside its own session, so the call could not pass
/// through Conversation, which runs it. The tools are ignored and it answers in words.
public struct AppleModel: LanguageModel {
    public init() {}

    /// nil when ready, else why not.
    public static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(let r): return "\(r)"
        }
    }

    public func reply(to messages: [ChatMessage], tools: [ToolSpec]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    // The earlier turns go in as the session's own transcript, which the model reads as
                    // its history; replaying them inside the prompt made it repeat its last answer.
                    func text(_ s: String) -> Transcript.Segment { .text(Transcript.TextSegment(content: s)) }
                    var entries: [Transcript.Entry] = []
                    for m in messages.dropLast() {
                        switch m.role {
                        case .system: entries.append(.instructions(Transcript.Instructions(segments: [text(m.content)], toolDefinitions: [])))
                        case .user: entries.append(.prompt(Transcript.Prompt(segments: [text(m.content)])))
                        case .assistant: entries.append(.response(Transcript.Response(assetIDs: [], segments: [text(m.content)])))
                        case .tool: break  // never sent: it makes no calls
                        }
                    }
                    let session = LanguageModelSession(transcript: Transcript(entries: entries))
                    let prompt = messages.last?.content ?? ""
                    // streamResponse yields the whole text so far each time; pass on only what is new.
                    var sent = ""
                    for try await snapshot in session.streamResponse(to: prompt) {
                        let text = snapshot.content
                        if text.hasPrefix(sent) {
                            let new = String(text.dropFirst(sent.count))
                            if !new.isEmpty { continuation.yield(.text(new)) }
                        }
                        sent = text
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
