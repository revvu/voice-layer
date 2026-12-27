import Foundation
import Security

/// Hosted models' keys, kept in the login Keychain under service "Voice", one account per provider
/// (the row's `key` field, for example "openrouter"). Never written to a file.
public enum KeyStore {
    static let service = "Voice"

    public static func read(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func save(_ value: String, account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// Builds the model behind a row.
public enum ModelFactory {
    /// `claudeDir` is where a Claude Code or agent-link row keeps its session folders (voice-check sets it and keeps them);
    /// `claude` is Claude Code's path, when not asked of the login shell. `systemPrompt` (default: the bundled one)
    /// and `config` (the app's config file, nil for the plain conversation) are what a Claude Code or agent-link row's session is
    /// started with, so an app's first turn finds it ready; other rows take both from each request.
    public static func make(_ m: ModelsFile.Model, systemPrompt: String? = nil, config: URL? = nil,
                            token: (String) -> String? = KeyStore.read,
                            claude: String? = nil, claudeDir: URL? = nil) -> (any LanguageModel)? {
        if m.isApple { return AppleModel() }
        if m.isClaudeCode {
            return ClaudeCodeModel(model: m.id, systemPrompt: systemPrompt ?? (try? Resources.systemPrompt()) ?? "",
                                   config: config, claude: claude,
                                   sessionsRoot: claudeDir ?? ClaudeCodeModel.defaultSessionsRoot,
                                   keepFolders: claudeDir != nil)
        }
        if m.isAgentLink {
            return AgentLinkModel(model: m.agentLinkModel, provider: m.agentLinkProvider,
                                  systemPrompt: systemPrompt ?? (try? Resources.systemPrompt()) ?? "", config: config,
                                  sessionsRoot: claudeDir ?? AgentLinkModel.defaultSessionsRoot,
                                  keepFolders: claudeDir != nil)
        }
        guard let base = m.baseURL, let url = URL(string: base) else { return nil }
        var extra: [String: any Sendable] = [:]
        // Local servers run open models whose chat templates may think aloud first; turn that off
        // (the experiments measured every model this way).
        if !m.isHosted { extra["chat_template_kwargs"] = ["enable_thinking": false] }
        // gpt-oss is a reasoning model; its row's notes ask for low effort.
        if m.id.contains("gpt-oss") { extra["reasoning_effort"] = "low" }
        return OpenAIStyleClient(baseURL: url, model: m.id, token: m.key.flatMap(token), extraBody: extra)
    }
}

extension ModelFactory {
    /// The model of one instance: the row's model, started for `app` (nil: the plain conversation) with the
    /// prompt its turns will send, `base` with the app's sentence added, and the app's config file.
    public static func make(_ m: ModelsFile.Model, for app: HostApp?, systemPrompt base: String,
                            claude: String? = nil, claudeDir: URL? = nil) -> (any LanguageModel)? {
        make(m, systemPrompt: app.map { $0.systemPrompt(base) } ?? base, config: app?.file, claude: claude,
             claudeDir: claudeDir)
    }
}
