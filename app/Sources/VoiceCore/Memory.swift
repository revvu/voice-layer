/// The conversation so far: the last few exchanges (one thing he said and the reply), oldest first.
/// It lives only in memory, so it is gone when the app quits; the app clears it when the model changes.
public struct Memory: Equatable, Sendable {
    public struct Exchange: Equatable, Sendable {
        public let said: String
        /// nil when he stopped the reply before any of it was spoken.
        public let reply: String?
        public init(said: String, reply: String?) {
            self.said = said
            self.reply = reply
        }
    }

    public let limit: Int
    public private(set) var exchanges: [Exchange] = []

    public init(limit: Int = 6) { self.limit = limit }

    public mutating func add(_ exchange: Exchange) {
        exchanges.append(exchange)
        if exchanges.count > limit { exchanges.removeFirst(exchanges.count - limit) }
    }

    public mutating func clear() { exchanges.removeAll() }

    /// The system prompt, the remembered exchanges and the new turn. Two things he said in a row
    /// (a reply he stopped before it spoke) are joined into one message, since some chat templates
    /// require user and assistant to alternate.
    public func messages(system: String, newTurn: String) -> [ChatMessage] {
        var out = [ChatMessage(.system, system)]
        func addUser(_ text: String) {
            if let last = out.last, last.role == .user {
                out[out.count - 1] = ChatMessage(.user, last.content + "\n" + text)
            } else {
                out.append(ChatMessage(.user, text))
            }
        }
        for e in exchanges {
            addUser(e.said)
            if let r = e.reply { out.append(ChatMessage(.assistant, r)) }
        }
        addUser(newTurn)
        return out
    }
}
