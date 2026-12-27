import AppKit
import Foundation
import SwiftUI
import Testing
@testable import VoiceCore
@testable import VoiceUI

/// Voice in the menu bar: the icon's shapes (V9), the menu's rows (V10) and the listening pill (V11, V14, V15).
@MainActor
struct MenuBarTests {
    // MARK: - The icon (V9)

    @Test func theIconsShapesAreTheBoards() {
        #expect(MenuBarIcon.side == 16)
        #expect(MenuBarIcon(.idle) == MenuBarIcon(core: 5, coreAlpha: 1, ring: nil))
        #expect(MenuBarIcon(.listening) == MenuBarIcon(core: 3, coreAlpha: 1, ring: .init(radius: 6.25, stroke: 1.5)))
        #expect(MenuBarIcon(.thinking) == MenuBarIcon(core: 3, coreAlpha: CGFloat(0x59) / 255, ring: nil))
        #expect(MenuBarIcon(.speaking) == MenuBarIcon(core: 4, coreAlpha: 1, ring: .init(radius: 6.75, stroke: 2.5)))
    }

    @Test func theIconIsATemplateImageOfTheBoardsSize() {
        for state in TurnState.allCases {
            let image = MenuBarIcon(state).image
            #expect(image.isTemplate)
            #expect(image.size == NSSize(width: 16, height: 16))
        }
    }

    /// The drawn image, at 2x: alpha at the centre, on the ring's centre line, and between core and ring.
    @Test func theImageDrawsTheShapes() throws {
        func alpha(_ state: TurnState, x: Double, y: Double) throws -> Double {
            let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8,
                                                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            MenuBarIcon(state).image.draw(in: NSRect(x: 0, y: 0, width: 32, height: 32))
            NSGraphicsContext.restoreGraphicsState()
            return Double(try #require(rep.colorAt(x: Int(x * 2), y: Int(y * 2))).alphaComponent)
        }
        // The centre: solid, except thinking's 0x59 / 255.
        #expect(try alpha(.idle, x: 8, y: 8) == 1)
        #expect(try alpha(.listening, x: 8, y: 8) == 1)
        #expect(abs(try alpha(.thinking, x: 8, y: 8) - Double(0x59) / 255) < 0.01)
        #expect(try alpha(.speaking, x: 8, y: 8) == 1)
        // 4 from the centre: inside the resting core (5), outside thinking's (3), and in the gap of the two rings.
        #expect(try alpha(.idle, x: 12, y: 8) == 1)
        #expect(try alpha(.thinking, x: 12, y: 8) == 0)
        #expect(try alpha(.listening, x: 12, y: 8) == 0)
        // On the rings: listening's spans 5.5 to 7, speaking's 5.5 to 8.
        #expect(try alpha(.listening, x: 14.25, y: 8) == 1)
        #expect(try alpha(.speaking, x: 14.75, y: 8) == 1)
        #expect(try alpha(.idle, x: 14.25, y: 8) == 0)
        #expect(try alpha(.thinking, x: 14.25, y: 8) == 0)
    }

    // MARK: - The menu (V10)

    /// V10's sample rows; only the id, the name and the key account matter to the menu.
    static func models() throws -> [ModelsFile.Model] {
        let rows: [(id: String, name: String, runtime: String, hosted: Bool, key: String?)] = [
            ("apple", "Apple Intelligence", "apple", false, nil),
            ("qwen", "Qwen3 1.7B", "mlx", false, nil),
            ("gemma", "Gemma 3 4B", "ollama", false, nil),
            ("llama", "Llama 3.3 70B", "openrouter", true, "openrouter"),
            ("mistral", "Mistral Small 3", "openrouter", true, "openrouter"),
        ]
        let json: [[String: Any]] = rows.map { r in
            ["id": r.id, "name": r.name, "runtime": r.runtime, "where": r.hosted ? "hosted" : "mac",
             "base_url": NSNull(), "key": r.key ?? NSNull(), "download_gb": NSNull(), "params_b": NSNull(),
             "first_word_s": NSNull(), "tokens_per_s": NSNull(), "quality": NSNull(), "cost_month_usd": NSNull(),
             "notes": ""]
        }
        return try JSONDecoder().decode([ModelsFile.Model].self, from: JSONSerialization.data(withJSONObject: json))
    }

    /// V10 as drawn: Apple Intelligence chosen and recommended for conversation, Qwen3 1.7B recommended for work,
    /// Gemma 3 4B needing setup, the two hosted rows needing a key.
    static func picker(chosen: String = "apple", conversation: String = "apple", work: String = "qwen",
                       keySaved: Bool = false) throws -> PickerData {
        PickerData(models: try models(),
                   states: ["apple": .ready, "qwen": .ready, "gemma": .needsSetup("Install Ollama, then: ollama pull gemma"),
                            "llama": .needsKey, "mistral": .needsKey],
                   chosenModel: chosen, recommended: .init(conversation: conversation, work: work),
                   stt: [], chosenSTT: "", voices: [], chosenVoice: "", keySaved: keySaved)
    }

    @Test func theMenusRowsAreTheBoards() throws {
        let rows = MenuBarMenu.rows(picker: try Self.picker(), level: .clickToTalk, attachedName: "Brindle")
        #expect(rows == [
            MenuRow(.attached, title: "Attached to Brindle", enabled: false),
            MenuRow(.separator),
            MenuRow(.heading, title: "Model", enabled: false),
            MenuRow(.model(id: "apple"), title: "Apple Intelligence", checked: true, trailing: "Recommended for conversation"),
            MenuRow(.model(id: "qwen"), title: "Qwen3 1.7B", trailing: "Recommended for work (app tools)"),
            MenuRow(.model(id: "gemma"), title: "Gemma 3 4B", enabled: false, trailing: "Needs setup"),
            MenuRow(.model(id: "llama"), title: "Llama 3.3 70B", enabled: false, trailing: "Needs a key"),
            MenuRow(.model(id: "mistral"), title: "Mistral Small 3", enabled: false, trailing: "Needs a key"),
            MenuRow(.separator),
            MenuRow(.openWindow, title: "Open Window"),
            MenuRow(.quit, title: "Quit Voice"),
        ])
    }

    /// The menu built from the models Voice offers shows exactly its rows: Gemma, each Claude model twice, and the two
    /// Codex models last.
    @Test func theMenuOffersTheKeptModels() throws {
        let f = try ModelsFile.load(repoRoot.appendingPathComponent("experiments/models.json")).offeredOnly()
        let picker = PickerData(models: f.models, states: [:], chosenModel: f.startModel, recommended: f.recommended,
                                stt: [], chosenSTT: "", voices: [], chosenVoice: "", keySaved: false)
        let models = MenuBarMenu.rows(picker: picker, level: .clickToTalk, attachedName: nil)
            .filter { if case .model = $0.kind { true } else { false } }
        #expect(models == [
            MenuRow(.model(id: "mlx-community/gemma-4-e2b-it-4bit"), title: "Gemma 4 E2B", trailing: "Recommended for conversation"),
            MenuRow(.model(id: "agent-link/claude-opus-5-5"), title: "Claude Opus", checked: true,
                    trailing: "Recommended for work (app tools)"),
            MenuRow(.model(id: "agent-link/claude-haiku-5-5"), title: "Claude Haiku"),
            MenuRow(.model(id: "claude-opus-5-5"), title: "Claude Opus (direct)"),
            MenuRow(.model(id: "claude-haiku-5-5"), title: "Claude Haiku (direct)"),
            MenuRow(.model(id: "agent-link/codex/gpt-6.3-astra"), title: "GPT-6.3-Astra (Codex)"),
            MenuRow(.model(id: "agent-link/codex/gpt-6-luna"), title: "GPT-6-Luna (Codex)"),
        ])
    }

    @Test func noAppAttachedWithoutAFileAndAtLevelsTwoAndThree() throws {
        let picker = try Self.picker()
        func first(_ level: Level, _ name: String?) -> MenuRow {
            MenuBarMenu.rows(picker: picker, level: level, attachedName: name)[0]
        }
        let none = MenuRow(.attached, title: "No app attached", enabled: false)
        #expect(first(.clickToTalk, nil) == none)
        #expect(first(.handsFree, "Brindle") == none)
        #expect(first(.interrupt, "Brindle") == none)
        #expect(first(.clickToTalk, "Brindle").title == "Attached to Brindle")
    }

    /// The check is the chosen row and only that row, wherever the two labels sit.
    @Test func aRecommendationNeverMovesTheCheck() throws {
        for (conversation, work) in [("apple", "qwen"), ("qwen", "apple"), ("gemma", "gemma"), ("mistral", "llama")] {
            let rows = MenuBarMenu.rows(picker: try Self.picker(chosen: "qwen", conversation: conversation, work: work),
                                        level: .clickToTalk, attachedName: nil)
            #expect(rows.filter(\.checked).map(\.kind) == [.model(id: "qwen")])
        }
        // With no saved pick among the rows, no row is checked: a label is never a pick.
        let none = MenuBarMenu.rows(picker: try Self.picker(chosen: ""), level: .clickToTalk, attachedName: nil)
        #expect(none.filter(\.checked).isEmpty)
    }

    /// A row holding both labels shows both, conversation first, as the picker does (V17); its state comes last.
    @Test func aRowHoldingBothLabelsShowsBoth() throws {
        func trailing(_ id: String) throws -> String? {
            MenuBarMenu.rows(picker: try Self.picker(conversation: id, work: id), level: .clickToTalk, attachedName: nil)
                .first { $0.kind == .model(id: id) }?.trailing
        }
        #expect(try trailing("qwen") == "Recommended for conversation · Recommended for work (app tools)")
        #expect(try trailing("gemma") == "Recommended for conversation · Recommended for work (app tools) · Needs setup")
    }

    // MARK: - The one row-state rule

    /// Once a key is saved for the chosen row's account, no row of that account reads "Needs a key".
    @Test func aSavedKeyClearsNeedsAKey() throws {
        let models = try Self.models()
        let llama = models[3], mistral = models[4], gemma = models[2]
        // Chosen hosted row, key saved: both rows of the account are ready, in the picker's rule and in the menu.
        let saved = try Self.picker(chosen: "llama", keySaved: true)
        #expect(saved.rowState(llama) == .ready)
        #expect(saved.rowState(mistral) == .ready)
        #expect(saved.rowState(gemma) == .needsSetup("Install Ollama, then: ollama pull gemma"))
        let rows = MenuBarMenu.rows(picker: saved, level: .clickToTalk, attachedName: nil)
        #expect(rows.first { $0.kind == .model(id: "mistral") } == MenuRow(.model(id: "mistral"), title: "Mistral Small 3"))
        // No key saved: they still need one.
        #expect(try Self.picker(chosen: "llama").rowState(mistral) == .needsKey)
        // A key saved for another account's chosen row changes nothing: a row with no key account is chosen.
        #expect(try Self.picker(chosen: "apple", keySaved: true).rowState(llama) == .needsKey)
        // A row not probed yet has no state.
        var unprobed = try Self.picker()
        unprobed.states = [:]
        #expect(unprobed.rowState(llama) == nil)
    }

    // MARK: - The pill (V11, V14, V15)

    /// V14's rule: from the tap that starts listening until the reply starts speaking; hidden at rest and while
    /// speaking.
    @Test func thePillShowsWhileListeningAndThinking() {
        #expect(pillShown(.listening))
        #expect(pillShown(.thinking))
        #expect(!pillShown(.idle))
        #expect(!pillShown(.speaking))
    }

    /// The window's listening geometry times 12/112: core 12, halo 19.7 at the drawn level, colours unchanged.
    @Test func thePillIsTheWindowsListeningShapeScaled() {
        #expect(ListeningPill.size == CGSize(width: 54, height: 32))
        for level in [0, 0.3, 0.6, 1.0] {
            for reduceMotion in [false, true] {
                let window = Stage.geometry(state: .listening, level: level, breathe: false, reduceMotion: reduceMotion)
                let pill = ListeningPill.geometry(level: level, reduceMotion: reduceMotion)
                #expect(abs(pill.core - window.core * 12 / 112) < 1e-9)
                #expect(abs(pill.halo - window.halo * 12 / 112) < 1e-9)
                #expect(pill.coreColor == window.coreColor)
                #expect(pill.haloColor == window.haloColor)
            }
        }
        let drawn = ListeningPill.geometry(level: 0.6, reduceMotion: false)
        #expect(abs(drawn.core - 12) < 1e-9)
        #expect(abs(drawn.halo - 19.714) < 0.001)
        #expect(drawn.coreColor == Palette.cobalt)
    }

    /// V15's thinking shape: the window's calm core (96 across there) times 12/112, in the window's own colour,
    /// with no halo; and the same 20-point slot as listening, so the name does not move when the state changes.
    @Test func theThinkingPillIsTheWindowsThinkingShapeScaled() {
        let window = Stage.geometry(state: .thinking, level: 0, breathe: false, reduceMotion: false)
        let pill = ListeningPill.geometry(state: .thinking, level: 0, reduceMotion: false)
        #expect(abs(pill.core - 96.0 * 12 / 112) < 1e-9)
        #expect(pill.coreColor == window.coreColor && pill.coreColor != Palette.cobalt)
        #expect(pill.halo <= pill.core || pill.haloColor == .clear)
        #expect(ListeningPill.slot == 20)
        // Any other state draws as listening: the pill is never shown at rest or while speaking.
        #expect(ListeningPill(state: .speaking, level: 0).state == .listening)
        #expect(ListeningPill(state: .thinking, level: 0, appName: "Calendar").state == .thinking)
    }

    /// The pill, the menu's row and the window's line are handed the one name, AppTurns.nextTurnApp, so they agree.
    @Test func thePillTheMenuRowAndTheWindowLineShowTheNextTurnsApp() async throws {
        let r = ActiveAppTests.Rig()
        func shown() throws -> [String?] {
            let name = r.turns.nextTurnApp
            let row = MenuBarMenu.rows(picker: try Self.picker(), level: r.conversation.level, attachedName: name)[0]
            let window = VoiceWindow(state: .idle, level: 0, modelName: "M", line: name, pickerOpen: .constant(false),
                                     onPress: {}) { EmptyView() }
            return [ListeningPill(level: 0, appName: name).appName, window.line,
                    row.title.hasPrefix("Attached to ") ? String(row.title.dropFirst("Attached to ".count)) : nil]
        }
        r.turns.activated("clock")
        #expect(try shown() == ["Clock", "Clock", "Clock"])
        await r.talk("Calendar, show me this month.")
        #expect(try shown() == ["Calendar", "Calendar", "Calendar"])
        r.turns.activated("finder")
        #expect(try shown() == [nil, nil, nil])
        r.turns.activated("clock")
        r.conversation.setLevel(.handsFree)
        #expect(try shown() == [nil, nil, nil])
    }

    /// V15's paddings with a name: the border's 1 and 10, the 20 slot, 8, the name, 14 and the border's 1; with no
    /// name the capsule is V11's 54.
    @Test func thePillsWidthFollowsItsName() {
        #expect(ListeningPill.named.leading == 11 && ListeningPill.named.gap == 8 && ListeningPill.named.trailing == 15)
        func width(_ name: String?) -> CGFloat {
            let host = NSHostingView(rootView: ListeningPill(level: 0.6, appName: name, animated: false))
            return host.fittingSize.width
        }
        #expect(width(nil) == 54)
        let short: CGFloat = width("Clock")
        let long: CGFloat = width("Brindle Desktop")
        #expect(short > 54)
        #expect(long > short)
        let text = NSAttributedString(string: "Clock", attributes: [.font: NSFont.systemFont(ofSize: 13)])
        let expected: CGFloat = 1 + 10 + 20 + 8 + 14 + 1 + text.size().width
        #expect(abs(short - expected) < 1.5)
        let host = NSHostingView(rootView: ListeningPill(level: 0.6, appName: "Clock", animated: false))
        #expect(host.fittingSize.height == 32)
    }

    /// Centred, the capsule's top 8 below the menu bar's bottom, inside the panel's clear margin.
    @Test func thePillSitsUnderTheMenuBar() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        // The bar shown: the visible frame ends at its bottom (a 38-point bar on a Mac with a notch).
        let shown = ListeningPill.panelFrame(screen: screen, visible: CGRect(x: 0, y: 0, width: 1512, height: 944),
                                             safeTop: 38, thickness: 24)
        // Wide enough for the widest capsule, which the view centres in it.
        #expect(shown == CGRect(x: 572, y: 880, width: 368, height: 80))
        // The bar hiding itself: the taller of the notch's inset and the status bar's thickness.
        let hidden = ListeningPill.panelFrame(screen: screen, visible: screen, safeTop: 38, thickness: 24)
        let hiddenY: CGFloat = 880  // 982 - 38 - 8 - 32 - 24
        #expect(hidden.minY == hiddenY)
        let noNotch = ListeningPill.panelFrame(screen: screen, visible: screen, safeTop: 0, thickness: 24)
        let noNotchY: CGFloat = 894  // 982 - 24 - 8 - 32 - 24
        #expect(noNotch.minY == noNotchY)
        // A second screen to the left keeps the pill on that screen.
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let onLeft = ListeningPill.panelFrame(screen: left, visible: CGRect(x: -1920, y: 0, width: 1920, height: 1055),
                                              safeTop: 0, thickness: 24)
        #expect(onLeft.midX == CGFloat(-960))
    }
}
