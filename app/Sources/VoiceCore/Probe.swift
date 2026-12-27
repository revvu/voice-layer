import Foundation

// What this is for: telling the picker whether each model row can answer right now, so a model that is not
// installed or not running says what to install instead of failing mid-turn.
// Why no library: it is one GET of an OpenAI-style server's `models` list with a 0.5 s timeout, plus Apple's
// availability and a Keychain lookup; no package answers "is this model served here". A Claude Code row asks
// Claude Code's status instead (its version and its sign-in), and an agent-link row asks agentlinkd for its accounts;
// neither sends Claude or Codex a message. Frozen by the probe tests
// in OpenAIStyleClientTests.swift.

public enum RowState: Equatable, Sendable {
    case ready
    case needsSetup(String)
    case needsKey
}

public struct Probe: Sendable {
    let session: URLSession
    let hasKey: @Sendable (String) -> Bool
    let claudeStatus: @Sendable () async -> ClaudeCodeStatus
    let agentLinkStatus: @Sendable (String) async -> AgentLinkStatus

    /// `claudeStatus` is asked for a Claude Code row; by default, of the Claude Code his login shell finds.
    /// `agentLinkStatus` is asked for an agent-link row, with the row's provider; by default, of agentlinkd at its usual
    /// socket.
    public init(session: URLSession = .shared, hasKey: @escaping @Sendable (String) -> Bool,
                claudeStatus: (@Sendable () async -> ClaudeCodeStatus)? = nil,
                agentLinkStatus: (@Sendable (String) async -> AgentLinkStatus)? = nil) {
        self.session = session
        self.hasKey = hasKey
        self.claudeStatus = claudeStatus ?? { await ClaudeCode.status(claude: ClaudeCode.found.value?.claude) }
        self.agentLinkStatus = agentLinkStatus ?? { await AgentLinkService.status(provider: $0) }
    }

    public func state(of m: ModelsFile.Model) async -> RowState {
        if m.isApple {
            return AppleModel.unavailableReason == nil ? .ready : .needsSetup(RowText.setupLine(m))
        }
        if m.isClaudeCode {
            let status = await claudeStatus()
            return status == .ready ? .ready : .needsSetup(RowText.setupLine(m, claude: status))
        }
        if m.isAgentLink {
            let status = await agentLinkStatus(m.agentLinkProvider)
            return status == .ready ? .ready : .needsSetup(RowText.setupLine(m, agentLink: status))
        }
        if let account = m.key, !hasKey(account) { return .needsKey }
        if m.isHosted { return .ready }
        guard let base = m.baseURL, let url = URL(string: base)?.appendingPathComponent("models") else {
            return .needsSetup(RowText.setupLine(m))
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 0.5
        guard let (data, response) = try? await session.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200 else {
            return .needsSetup(RowText.setupLine(m))
        }
        return Self.lists(data, id: m.id) ? .ready : .needsSetup(RowText.setupLine(m))
    }

    /// Whether a `models` response lists this id.
    public static func lists(_ data: Data, id: String) -> Bool {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = obj["data"] as? [[String: Any]] else { return false }
        return rows.contains { ($0["id"] as? String) == id }
    }
}
