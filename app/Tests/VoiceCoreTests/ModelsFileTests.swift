import Foundation
import Testing
@testable import VoiceCore
import VoiceTestSupport

let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..").standardizedFileURL

@Suite struct ModelsFileTests {
    @Test func decodesTheExperimentsModelsFile() throws {
        let f = try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json"))
        #expect(f.version == 1)
        #expect(f.model(f.defaultModel) != nil)
        #expect(f.stt.contains { $0.id == f.defaultSTT })
        #expect(f.models.contains { $0.isApple })
        #expect(f.models.contains { $0.isHosted && $0.key == "openrouter" })
    }

    /// The start model moved to agent-link once voice-check measured it adding no time to the first word (Dec 21).
    @Test func aFreshInstallStartsOnClaudeOpusThroughAgentLinkAndASavedPickIsKept() throws {
        let f = try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json"))
        #expect(f.startModel == "agent-link/claude-opus-5-5")
        #expect(f.model(f.startModel)?.isAgentLink == true)
        #expect(f.pick(saved: nil) == "agent-link/claude-opus-5-5")
        #expect(f.pick(saved: f.defaultModel) == f.defaultModel)
        // A pick saved before agent-link stays on its direct Claude Code row.
        #expect(f.pick(saved: "claude-haiku-5-5") == "claude-haiku-5-5")
        // A saved pick the file no longer has falls back to the start model.
        #expect(f.pick(saved: "gone") == "agent-link/claude-opus-5-5")
    }

    /// voice-serve runs on a server with no agentlinkd, so an agent-link pick answers on the direct row of its model.
    @Test func voiceServeAnswersAnAgentLinkPickOnItsDirectRow() throws {
        let f = try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json"))
        #expect(f.headlessPick(saved: nil) == "claude-opus-5-5")
        #expect(f.headlessPick(saved: "agent-link/claude-haiku-5-5") == "claude-haiku-5-5")
        #expect(f.headlessPick(saved: "claude-haiku-5-5") == "claude-haiku-5-5")
        #expect(f.headlessPick(saved: f.defaultModel) == f.defaultModel)
        // A Codex row has no direct row to give way to, so it stays as picked.
        #expect(f.headlessPick(saved: "agent-link/codex/gpt-6-luna") == "agent-link/codex/gpt-6-luna")
    }

    /// Voice offers Gemma 4 E2B, Claude Opus and Claude Haiku, each Claude model on two rows (through agent-link first,
    /// then direct, the fallback), and two Codex models through agent-link, listed last because they measured slower
    /// and less reliable with tools. The limited file holds exactly them, with the start, default and recommended rows.
    @Test func voiceOffersGemma4E2BTheClaudeModelsAndTwoCodexModels() throws {
        let f = try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json")).offeredOnly()
        #expect(f.models.map(\.id) == ["mlx-community/gemma-4-e2b-it-4bit", "agent-link/claude-opus-5-5",
                                       "agent-link/claude-haiku-5-5", "claude-opus-5-5", "claude-haiku-5-5",
                                       "agent-link/codex/gpt-6.3-astra", "agent-link/codex/gpt-6-luna"])
        #expect(f.models.map(\.name) == ["Gemma 4 E2B", "Claude Opus", "Claude Haiku", "Claude Opus (direct)",
                                         "Claude Haiku (direct)", "GPT-6.3-Astra (Codex)", "GPT-6-Luna (Codex)"])
        // The work recommendation shows on the row the app starts on, not on its fallback.
        #expect(f.recommended.work == "agent-link/claude-opus-5-5")
        for id in [f.startModel, f.defaultModel, f.recommended.conversation, f.recommended.work] {
            #expect(f.model(id) != nil, "\(id)")
        }
    }

    /// A saved pick of a removed row, as the app reads it from its defaults, opens on Claude Opus.
    @Test func aSavedPickOfARemovedModelOpensOnClaudeOpus() throws {
        let d = ScratchDefaults()
        d.set("mlx-community/gemma-4-e4b-it-4bit", forKey: "model")
        let f = try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json")).offeredOnly()
        #expect(f.pick(saved: d.string(forKey: "model")) == "agent-link/claude-opus-5-5")
        #expect(f.pick(saved: "claude-haiku-5-5") == "claude-haiku-5-5")
    }

    @Test func rejectsAnEntryMissingAField() throws {
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: repoRoot.appendingPathComponent("experiments/models.json"))) as! [String: Any]
        var models = json["models"] as! [[String: Any]]
        models[0].removeValue(forKey: "first_word_s")
        json["models"] = models
        let data = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ModelsFile.self, from: data) }
    }

    @Test func decodesTheTwoRecommendations() throws {
        let f = try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json"))
        #expect(f.recommended.conversation == f.defaultModel)
        #expect(f.model(f.recommended.work)?.isClaudePlan == true)
    }

    @Test func rejectsARecommendationNamingNoRow() throws {
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: repoRoot.appendingPathComponent("experiments/models.json"))) as! [String: Any]
        for pick in ["conversation", "work"] {
            var recommended = json["recommended"] as! [String: Any]
            let kept = recommended
            recommended[pick] = "gone"
            json["recommended"] = recommended
            let data = try JSONSerialization.data(withJSONObject: json)
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(ModelsFile.self, from: data) }
            json["recommended"] = kept
        }
        // The file as written still decodes, so the refusals above are the changed id's doing.
        #expect(throws: Never.self) { try JSONDecoder().decode(ModelsFile.self, from: JSONSerialization.data(withJSONObject: json)) }
    }

    @Test func acceptsNullForAPresentField() throws {
        let f = try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json"))
        #expect(f.models.contains { $0.firstWordS == nil })
    }
}

@Suite struct RowTextTests {
    func row(_ fields: [String: Any]) throws -> ModelsFile.Model {
        var base: [String: Any] = [
            "id": "x", "name": "X", "runtime": "mlx", "where": "mac", "base_url": "http://127.0.0.1:8080/v1", "key": NSNull(),
            "download_gb": 3.58, "params_b": 2.0, "first_word_s": 0.2, "tokens_per_s": 67.3, "quality": 4.1, "cost_month_usd": 0,
            "notes": "Install and launch: cd experiments && uv run mlx_lm.server --model x --port 8080. Gemma Terms of Use.",
        ]
        for (k, v) in fields { base[k] = v }
        return try JSONDecoder().decode(ModelsFile.Model.self, from: JSONSerialization.data(withJSONObject: base))
    }

    @Test func factsLineFollowsTheBoard() throws {
        #expect(RowText.facts(try row([:])) == "On this Mac · First word in about 0.2 s · Free · 3.6 GB")
        #expect(RowText.facts(try row(["where": "hosted", "download_gb": 0, "cost_month_usd": 1.0, "first_word_s": 0.5]))
                == "Hosted · First word in about 0.5 s · about $1 a month")
        #expect(RowText.facts(try row(["where": "hosted", "download_gb": 0, "first_word_s": NSNull(), "cost_month_usd": 0.06]))
                == "Hosted · First word not measured · about $0.06 a month")
    }

    /// V13: a Claude Code row is paid by his Claude plan, so its cost never reads "Free".
    @Test func aClaudeRowsFactsLineFollowsTheBoard() throws {
        let claude: [String: Any] = ["runtime": "claude-code", "where": "hosted", "base_url": NSNull(), "download_gb": 0,
                                     "quality": NSNull(), "cost_month_usd": 0]
        #expect(RowText.facts(try row(claude.merging(["first_word_s": 0.98]) { $1 }))
                == "Hosted · First word in about 1.0 s · Your Claude plan")
        #expect(RowText.facts(try row(claude.merging(["first_word_s": 0.66]) { $1 }))
                == "Hosted · First word in about 0.7 s · Your Claude plan")
        // Any other hosted row at no cost still reads "Free".
        #expect(RowText.facts(try row(["where": "hosted", "download_gb": 0, "first_word_s": 0.5]))
                == "Hosted · First word in about 0.5 s · Free")
        let file = try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json"))
        #expect(RowText.facts(file.model("claude-opus-5-5")!) == "Hosted · First word in about 1.0 s · Your Claude plan")
        #expect(RowText.facts(file.model("claude-haiku-5-5")!) == "Hosted · First word in about 0.7 s · Your Claude plan")
        #expect(RowText.dots(file.model("claude-opus-5-5")!.quality) == [0, 0, 0, 0, 0])
    }

    /// V17: each recommended row carries its line; a row holding both shows both, conversation first.
    @Test func recommendedLinesFollowTheBoard() throws {
        let file = try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json"))
        #expect(RowText.recommended(file.defaultModel, file.recommended) == ["Recommended for conversation"])
        // The file recommends Claude Opus's direct row for work; the label shows on its agent-link row, where the app starts.
        #expect(RowText.recommended("agent-link/claude-opus-5-5", file.recommended) == ["Recommended for work (app tools)"])
        #expect(RowText.recommended("claude-opus-5-5", file.recommended) == [])
        #expect(RowText.recommended("claude-haiku-5-5", file.recommended) == [])
        #expect(RowText.recommended("x", nil) == [])
        let both = try JSONDecoder().decode(ModelsFile.Recommended.self, from: Data(#"{"conversation": "x", "work": "x"}"#.utf8))
        #expect(RowText.recommended("x", both) == ["Recommended for conversation", "Recommended for work (app tools)"])
    }

    @Test func aClaudeRowsSetupLineFollowsClaudeCodesStatus() throws {
        let m = try row(["runtime": "claude-code", "where": "hosted", "base_url": NSNull()])
        #expect(RowText.setupLine(m, claude: .notFound) == "Install Claude Code")
        #expect(RowText.setupLine(m, claude: .tooOld) == "Update Claude Code")
        #expect(RowText.setupLine(m, claude: .signedOut) == "Sign in to Claude Code")
    }

    @Test func qualityRoundsToTheNearestHalfDot() {
        #expect(RowText.dots(4.1) == [1, 1, 1, 1, 0])
        #expect(RowText.dots(4.3) == [1, 1, 1, 1, 0.5])
        #expect(RowText.dots(2.6) == [1, 1, 0.5, 0, 0])
        #expect(RowText.dots(nil) == [0, 0, 0, 0, 0])
    }

    @Test func setupLineComesFromTheRuntime() throws {
        #expect(RowText.setupLine(try row([:])) == "Install and launch: cd experiments && uv run mlx_lm.server --model x --port 8080")
        #expect(RowText.setupLine(try row(["runtime": "ollama", "id": "gemma3:4b"])) == "Install Ollama, then: ollama pull gemma3:4b")
        #expect(RowText.setupLine(try row(["runtime": "apple"])) == "Turn on Apple Intelligence")
        #expect(RowText.keyHeading("openrouter") == "OpenRouter key")
    }
}
