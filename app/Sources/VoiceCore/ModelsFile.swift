import Foundation

/// The experiments' models file (experiments/models.json, bundled into the app): the models and
/// speech-to-text engines the picker offers, with their measured figures.
/// Every field must be present, even when its value is null, so a half-written row is an error, not a guess.
public struct ModelsFile: Decodable, Equatable, Sendable {
    public let version: Int
    public let measuredOn: String
    /// The pick among the models the experiments measured; voice-check runs it when no model is named.
    public let defaultModel: String
    /// The model a fresh install starts on, while no pick is saved.
    public let startModel: String
    /// The two rows the picker labels. Labels only: nothing sets the model from them.
    public private(set) var recommended: Recommended
    public let defaultSTT: String
    public private(set) var models: [Model]
    public let stt: [STT]

    /// the author's two picks, as model ids: one for conversation, one for work (running an app's tool).
    public struct Recommended: Decodable, Equatable, Sendable {
        public let conversation: String
        public var work: String
    }

    public struct Model: Decodable, Equatable, Sendable, Identifiable {
        public let id: String
        public let name: String
        /// mlx, llama.cpp, ollama, apple, or a hosted provider (openrouter, groq, …).
        public let runtime: String
        /// "mac" or "hosted".
        public let `where`: String
        public let baseURL: String?
        /// The Keychain account holding this row's key, or nil when it needs none.
        public let key: String?
        public let downloadGB: Double?
        public let paramsB: Double?
        public let firstWordS: Double?
        public let tokensPerS: Double?
        public let quality: Double?
        public let costMonthUSD: Double?
        public let notes: String

        public var isHosted: Bool { `where` == "hosted" }
        public var isApple: Bool { runtime == "apple" }
        /// Claude through the Claude Code he is signed in to.
        public var isClaudeCode: Bool { runtime == "claude-code" }
        /// Claude or Codex through agent-link, the daemon that runs Claude Code and Codex for apps on this Mac.
        public var isAgentLink: Bool { runtime == "agent-link" }
        /// The provider agentlinkd runs the row on: "codex" for an id "agent-link/codex/<model>", else "claude", so the
        /// Claude rows' ids (and picks saved on them) stay as they were.
        public var agentLinkProvider: String {
            isAgentLink && id.hasPrefix(AgentLinkService.codexRowPrefix) ? AgentLinkService.codex : AgentLinkService.claude
        }
        /// Paid by the plan Claude Code is signed in to, on either path.
        public var isClaudePlan: Bool { isClaudeCode || (isAgentLink && agentLinkProvider == AgentLinkService.claude) }
        /// Paid by the ChatGPT plan Codex is signed in to.
        public var isChatGPTPlan: Bool { isAgentLink && agentLinkProvider == AgentLinkService.codex }
        /// The model's full id as agentlinkd takes it: the row's id without its "agent-link/" (or "agent-link/codex/")
        /// prefix.
        public var agentLinkModel: String {
            for prefix in [AgentLinkService.codexRowPrefix, AgentLinkService.rowPrefix] where isAgentLink && id.hasPrefix(prefix) {
                return String(id.dropFirst(prefix.count))
            }
            return id
        }

        enum CodingKeys: String, CodingKey {
            case id, name, runtime, `where`, key, notes, quality
            case baseURL = "base_url", downloadGB = "download_gb", paramsB = "params_b"
            case firstWordS = "first_word_s", tokensPerS = "tokens_per_s", costMonthUSD = "cost_month_usd"
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            name = try c.decode(String.self, forKey: .name)
            runtime = try c.decode(String.self, forKey: .runtime)
            `where` = try c.decode(String.self, forKey: .where)
            // decode(Optional) throws keyNotFound for a missing key but accepts null.
            baseURL = try c.decode(String?.self, forKey: .baseURL)
            key = try c.decode(String?.self, forKey: .key)
            downloadGB = try c.decode(Double?.self, forKey: .downloadGB)
            paramsB = try c.decode(Double?.self, forKey: .paramsB)
            firstWordS = try c.decode(Double?.self, forKey: .firstWordS)
            tokensPerS = try c.decode(Double?.self, forKey: .tokensPerS)
            quality = try c.decode(Double?.self, forKey: .quality)
            costMonthUSD = try c.decode(Double?.self, forKey: .costMonthUSD)
            notes = try c.decode(String.self, forKey: .notes)
        }
    }

    public struct STT: Decodable, Equatable, Sendable, Identifiable {
        public let id: String
        public let name: String
        /// parakeet, whisperkit, speechanalyzer, sfspeech.
        public let engine: String
        public let model: String?
        public let downloadGB: Double?
        public let wer: Double?
        public let latencyS: Double?
        public let notes: String

        enum CodingKeys: String, CodingKey {
            case id, name, engine, model, wer, notes
            case downloadGB = "download_gb", latencyS = "latency_s"
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            name = try c.decode(String.self, forKey: .name)
            engine = try c.decode(String.self, forKey: .engine)
            model = try c.decode(String?.self, forKey: .model)
            downloadGB = try c.decode(Double?.self, forKey: .downloadGB)
            wer = try c.decode(Double?.self, forKey: .wer)
            latencyS = try c.decode(Double?.self, forKey: .latencyS)
            notes = try c.decode(String.self, forKey: .notes)
        }
    }

    enum CodingKeys: String, CodingKey {
        case version, models, stt, recommended
        case measuredOn = "measured_on", defaultModel = "default_model", startModel = "start_model", defaultSTT = "default_stt"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        measuredOn = try c.decode(String.self, forKey: .measuredOn)
        defaultModel = try c.decode(String.self, forKey: .defaultModel)
        startModel = try c.decode(String.self, forKey: .startModel)
        recommended = try c.decode(Recommended.self, forKey: .recommended)
        defaultSTT = try c.decode(String.self, forKey: .defaultSTT)
        models = try c.decode([Model].self, forKey: .models)
        stt = try c.decode([STT].self, forKey: .stt)
        // A recommendation naming no row would label nothing, so it is an error like a half-written row.
        for id in [recommended.conversation, recommended.work] where !models.contains(where: { $0.id == id }) {
            throw DecodingError.dataCorruptedError(forKey: .recommended, in: c,
                                                   debugDescription: "recommended names \(id), which is not a model row")
        }
        // A work recommendation of a direct Claude Code row shows on the agent-link row of the same model, the path the
        // app starts on: the experiments measured the tool score on Claude Code, which agent-link runs with the same flags.
        if let work = models.first(where: { $0.id == recommended.work }), work.isClaudeCode,
           let linked = models.first(where: { $0.isAgentLink && $0.agentLinkModel == work.id }) {
            recommended.work = linked.id
        }
    }

    public static func load(_ url: URL) throws -> ModelsFile {
        try JSONDecoder().decode(ModelsFile.self, from: Data(contentsOf: url))
    }

    public func model(_ id: String) -> Model? { models.first { $0.id == id } }

    /// The models Voice offers, by id: the one home of the picker's and the menu's model list. models.json belongs to
    /// the experiments, which regenerate it with every measured row, so Voice's offer lives here, not there. The author
    /// keeps these three (Dec 7): Gemma 4 E2B for conversation, Claude Opus for work, Claude Haiku. Each Claude model
    /// has two rows: through agent-link, and direct through Claude Code, the fallback. Two Codex models on his ChatGPT
    /// plan run through agent-link only, as agent-link's plan asked (Dec 21): his Codex default and its small model.
    /// The picker follows models.json's order, which lists them last: measured Dec 22, both are slower to the first
    /// word than either Claude model and call tools less reliably (experiments/RESULTS.md).
    public static let offered = ["mlx-community/gemma-4-e2b-it-4bit",
                                 "agent-link/claude-opus-5-5", "agent-link/claude-haiku-5-5",
                                 "claude-opus-5-5", "claude-haiku-5-5",
                                 "agent-link/codex/gpt-6.3-astra", "agent-link/codex/gpt-6-luna"]

    /// The file limited to the offered rows, in the file's order: the app loads this, so everything it shows or
    /// builds sees only them, and a saved pick of any other row falls back to the start model (pick(saved:)).
    public func offeredOnly() -> ModelsFile {
        var f = self
        f.models = models.filter { Self.offered.contains($0.id) }
        return f
    }

    /// The model the app opens on: his saved pick while the file still has it, else the start model.
    public func pick(saved: String?) -> String {
        saved.flatMap { model($0)?.id } ?? startModel
    }

    /// The model voice-serve answers with: the same pick, but an agent-link row gives way to the direct Claude Code row
    /// of its model, because the server runs no agentlinkd. A model named on its command line is taken as it is.
    public func headlessPick(saved: String?) -> String {
        let id = pick(saved: saved)
        guard let row = model(id), row.isAgentLink, let direct = model(row.agentLinkModel), direct.isClaudeCode else { return id }
        return direct.id
    }
}

/// The picker's wording for a row, from V6, V13 (the Claude rows), V17 (the recommended lines) and design/README.md's field-to-text table.
public enum RowText {
    /// "On this Mac · First word in about 0.2 s · Free · 3.6 GB"
    public static func facts(_ m: ModelsFile.Model) -> String {
        var parts = [m.isHosted ? "Hosted" : "On this Mac"]
        if let f = m.firstWordS {
            parts.append("First word in about \(String(format: "%.1f", f)) s")
        } else {
            parts.append("First word not measured")
        }
        parts.append(cost(m))
        if let gb = m.downloadGB, gb > 0 { parts.append(String(format: "%.1f GB", gb)) }
        return parts.joined(separator: " · ")
    }

    /// A Claude row (Claude Code or agent-link) is paid by the plan Claude Code is signed in to, so it never reads "Free"
    /// (V13); a Codex row likewise by the ChatGPT plan Codex is signed in to.
    static func cost(_ m: ModelsFile.Model) -> String {
        if m.isClaudePlan { return "Your Claude plan" }
        if m.isChatGPTPlan { return "Your ChatGPT plan" }
        guard let usd = m.costMonthUSD, usd > 0 else { return "Free" }
        return "about $\(trim(usd)) a month"
    }

    /// 3.58 -> "3.58", 1.0 -> "1", 0.1 -> "0.1".
    static func trim(_ x: Double) -> String {
        var s = String(format: "%.2f", x)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    /// Quality 1 to 5 as five dots, rounded to the nearest half: 1 full, 0.5 half, 0 empty.
    public static func dots(_ quality: Double?) -> [Double] {
        let q = ((quality ?? 0) * 2).rounded() / 2
        return (0..<5).map { i in min(max(q - Double(i), 0), 1) }
    }

    /// The lines a row carries for the recommendations it holds (V17), conversation first; a row holding both shows both.
    public static func recommended(_ id: String, _ r: ModelsFile.Recommended?) -> [String] {
        guard let r else { return [] }
        return (r.conversation == id ? ["Recommended for conversation"] : [])
            + (r.work == id ? ["Recommended for work (app tools)"] : [])
    }

    /// The line under "Needs setup": what to install or start for this row. A Claude Code row's line follows
    /// Claude Code's status (not found, too old or signed out), and an agent-link row's agent-link's status (not
    /// running, or its provider's own account's line), which the probe passes in.
    public static func setupLine(_ m: ModelsFile.Model, claude: ClaudeCodeStatus = .notFound,
                                 agentLink: AgentLinkStatus = .notRunning) -> String {
        switch m.runtime {
        case "claude-code": return claude.setupLine ?? ""
        case "agent-link": return agentLink.setupLine ?? ""
        case "apple": return "Turn on Apple Intelligence"
        case "ollama": return "Install Ollama, then: ollama pull \(m.id)"
        default:
            // llama.cpp and MLX rows carry their launch command in the notes: "Install and launch: …. ".
            if let r = m.notes.range(of: "Install and launch: ") {
                let rest = m.notes[r.lowerBound...]
                let end = rest.range(of: ". ")?.lowerBound ?? rest.endIndex
                return String(rest[..<end])
            }
            return "Start its server at \(m.baseURL ?? "its address")"
        }
    }

    /// The heading of the key section for a hosted row: "OpenRouter key", "Groq key", ….
    public static func keyHeading(_ account: String) -> String {
        let names = ["openrouter": "OpenRouter", "groq": "Groq", "cerebras": "Cerebras", "gemini": "Gemini"]
        return "\(names[account] ?? account.capitalized) key"
    }
}
