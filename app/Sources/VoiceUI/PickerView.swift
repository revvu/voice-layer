import SwiftUI
import VoiceCore

/// Everything the picker shows, gathered by the app (or by voice-check for a render).
public struct PickerData {
    public struct Option: Identifiable, Equatable {
        public let id: String
        public let label: String
        public init(id: String, label: String) { self.id = id; self.label = label }
    }

    public var models: [ModelsFile.Model]
    /// Each row's live state; a row not probed yet shows no state line.
    public var states: [String: RowState]
    public var chosenModel: String
    /// The two rows that carry a "Recommended for …" line (V17). Labels only: nothing reads them to set the model.
    public var recommended: ModelsFile.Recommended?
    public var stt: [Option]
    public var chosenSTT: String
    public var voices: [Option]
    /// The voice of the place the Voice section sets (V16): the app the next turn talks to, or the plain conversation.
    public var chosenVoice: String
    /// That app's name, from its config file; nil is the plain conversation.
    public var voicePlace: String?
    /// The voices another place holds, by voice id, with that place's name: such a row is disabled.
    public var voiceHolders: [String: String]
    /// Whether a key is saved for the chosen hosted row's account.
    public var keySaved: Bool
    public var level: Level
    /// The levels built so far; the others show in the disabled style and do not respond.
    public var builtLevels: Set<Level>

    public init(models: [ModelsFile.Model], states: [String: RowState], chosenModel: String,
                recommended: ModelsFile.Recommended? = nil, stt: [Option], chosenSTT: String,
                voices: [Option], chosenVoice: String, voicePlace: String? = nil,
                voiceHolders: [String: String] = [:], keySaved: Bool, level: Level = .clickToTalk,
                builtLevels: Set<Level> = Set(Level.allCases)) {
        self.models = models
        self.states = states
        self.chosenModel = chosenModel
        self.recommended = recommended
        self.stt = stt
        self.chosenSTT = chosenSTT
        self.voices = voices
        self.chosenVoice = chosenVoice
        self.voicePlace = voicePlace
        self.voiceHolders = voiceHolders
        self.keySaved = keySaved
        self.level = level
        self.builtLevels = builtLevels
    }

    /// V16's fixed wording: the plain conversation as a voice's holder, and the Voice section's heading.
    public static let plainConversation = "Plain conversation"
    var voiceHeading: String { voicePlace.map { "Voice for \($0)" } ?? "Voice" }

    var chosenRow: ModelsFile.Model? { models.first { $0.id == chosenModel } }

    /// A row's state as shown, in the picker and in the menu: the one row-state rule.
    public func rowState(_ m: ModelsFile.Model) -> RowState? {
        // Once a key is saved, no row reads "Needs a key" for that account.
        if case .needsKey = states[m.id], keySaved, m.key == chosenRow?.key { return .ready }
        return states[m.id]
    }
}

public struct PickerActions {
    public var chooseModel: (String) -> Void
    public var chooseSTT: (String) -> Void
    public var chooseVoice: (String) -> Void
    public var saveKey: (String, String) -> Void
    public var chooseLevel: (Level) -> Void

    public init(chooseModel: @escaping (String) -> Void, chooseSTT: @escaping (String) -> Void,
                chooseVoice: @escaping (String) -> Void, saveKey: @escaping (String, String) -> Void,
                chooseLevel: @escaping (Level) -> Void = { _ in }) {
        self.chooseLevel = chooseLevel
        self.chooseModel = chooseModel
        self.chooseSTT = chooseSTT
        self.chooseVoice = chooseVoice
        self.saveKey = saveKey
    }

    public static let none = PickerActions(chooseModel: { _ in }, chooseSTT: { _ in }, chooseVoice: { _ in }, saveKey: { _, _ in })
}

/// The picker's content (V6; V13 for the Claude rows, V17 for the recommended lines, V16 for the Voice section), 420 wide: Level, Model, the key for a chosen hosted row, Speech to text and Voice.
public struct PickerView: View {
    let data: PickerData
    let actions: PickerActions
    @State private var keyText = ""

    public init(data: PickerData, actions: PickerActions) {
        self.data = data
        self.actions = actions
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Heading("Level")
                LevelControl(level: data.level, built: data.builtLevels, choose: actions.chooseLevel)
            }
            modelSection
            if let row = data.chosenRow, row.isHosted, let account = row.key {
                keySection(account)
            }
            HStack(alignment: .top, spacing: 20) {
                optionSection("Speech to text", data.stt, chosen: data.chosenSTT, choose: actions.chooseSTT)
                optionSection(data.voiceHeading, data.voices, chosen: data.chosenVoice, holders: data.voiceHolders,
                              choose: actions.chooseVoice)
            }
            .frame(width: 380)
        }
        .padding(20)
        .frame(width: 420, alignment: .topLeading)
        .background(Palette.ground)
    }

    private var modelSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Heading("Model")
            VStack(spacing: 0) {
                ForEach(Array(data.models.enumerated()), id: \.element.id) { i, m in
                    ModelRow(model: m, state: data.rowState(m), chosen: m.id == data.chosenModel,
                             recommended: RowText.recommended(m.id, data.recommended), last: i == data.models.count - 1)
                        .clickable { actions.chooseModel(m.id) }
                }
            }
            .frame(width: 380)
        }
    }

    @Environment(\.stillRender) private var stillRender

    private func keySection(_ account: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Heading(RowText.keyHeading(account))
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8).fill(Palette.ground)
                RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.ring, lineWidth: 1)
                let prompt = Text(data.keySaved ? "••••••••••••" : "Paste your key").foregroundStyle(Palette.placeholder)
                Group {
                    if stillRender {
                        // ImageRenderer cannot draw the AppKit field behind SecureField, so a still draws its empty look.
                        prompt
                    } else {
                        SecureField("", text: $keyText, prompt: prompt)
                            .textFieldStyle(.plain)
                            .onSubmit { actions.saveKey(account, keyText); keyText = "" }
                    }
                }
                .font(.system(size: 13))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 12)
            }
            .frame(width: 380, height: 34)
        }
    }

    /// A column of radio rows. A row with a holder (V16: a voice another place speaks in) is disabled: light ring,
    /// grey name, the holder's name under it, and no response to a click.
    private func optionSection(_ title: String, _ options: [PickerData.Option], chosen: String,
                               holders: [String: String] = [:], choose: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Heading(title)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(options) { o in
                    let holder = holders[o.id]
                    HStack(alignment: .top, spacing: 12) {
                        Radio(chosen: o.id == chosen, disabled: holder != nil)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(o.label)
                                .type(13, o.id == chosen ? .medium : .regular, lineHeight: 18)
                                .foregroundStyle(holder == nil ? Palette.ink : Palette.disabled)
                                .fixedSize(horizontal: false, vertical: true)
                            if let holder {
                                Text(holder).type(12, lineHeight: 16).foregroundStyle(Palette.textGrey)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .clickable { if holder == nil { choose(o.id) } }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The Level row: three options in a 380-wide segmented well (control fill, radius 10, padding 2, gap 2).
/// The chosen option is a white card with a soft shadow; an option not built yet is #B0B0B0 and does not respond.
struct LevelControl: View {
    let level: Level
    let built: Set<Level>
    let choose: (Level) -> Void

    static func label(_ l: Level) -> String {
        switch l {
        case .clickToTalk: return "Click to talk"
        case .handsFree: return "Hands-free"
        case .interrupt: return "Interrupt any time"
        }
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Level.allCases, id: \.self) { l in
                let chosen = l == level
                let enabled = built.contains(l)
                VStack(spacing: 2) {
                    Text("\(l.rawValue)")
                        .type(15, .semibold, lineHeight: 18)
                        .foregroundStyle(enabled ? Palette.ink : Palette.disabled)
                    Text(Self.label(l))
                        .type(12, chosen ? .medium : .regular, lineHeight: 16)
                        .foregroundStyle(!enabled ? Palette.disabled : chosen ? Palette.ink : Palette.darkGrey)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background {
                    if chosen {
                        // #1111111F 0 1 2: ink at 0x1F / 255, 1 down, 2 blur (CSS blur radius is twice SwiftUI's).
                        RoundedRectangle(cornerRadius: 8).fill(Palette.ground)
                            .shadow(color: Palette.ink.opacity(Double(0x1F) / 255), radius: 1, x: 0, y: 1)
                    }
                }
                .clickable { if enabled { choose(l) } }
            }
        }
        .padding(2)
        .frame(width: 380)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.controlFill))
    }
}

/// One model row: radio, name and quality dots, the facts line, a line per recommendation it holds (V17),
/// and a state line when it cannot answer.
struct ModelRow: View {
    let model: ModelsFile.Model
    let state: RowState?
    let chosen: Bool
    var recommended: [String] = []
    let last: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Radio(chosen: chosen)
                .padding(.top, 1)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center) {
                    Text(model.name)
                        .type(14, .semibold, lineHeight: 18)
                        .foregroundStyle(Palette.ink)
                    Spacer(minLength: 8)
                    QualityDots(values: RowText.dots(model.quality))
                }
                Text(RowText.facts(model))
                    .type(12, lineHeight: 16)
                    .foregroundStyle(Palette.textGrey)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(recommended, id: \.self) { line in
                    Text(line).type(12, lineHeight: 16).foregroundStyle(Palette.textGrey)
                }
                switch state {
                case .needsSetup(let line):
                    Text("Needs setup").type(12, .semibold, lineHeight: 16).foregroundStyle(Palette.ink)
                    Text(line).type(12, lineHeight: 16).foregroundStyle(Palette.darkGrey)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                case .needsKey:
                    Text("Needs a key").type(12, .semibold, lineHeight: 16).foregroundStyle(Palette.ink)
                case .ready, nil:
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
        .frame(width: 380, alignment: .leading)
        // The board's 1 pt bottom border sits below the padding, not inside it.
        .padding(.bottom, last ? 0 : 1)
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(Palette.hairline).frame(height: 1) }
        }
    }
}

/// Five 6-point dots, 3 apart: ink for a full point, half ink for a half, light grey for none.
struct QualityDots: View {
    let values: [Double]
    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(values.enumerated()), id: \.offset) { _, v in
                ZStack(alignment: .leading) {
                    Circle().fill(Palette.emptyDot)
                    if v >= 1 {
                        Circle().fill(Palette.ink)
                    } else if v > 0 {
                        Circle().fill(Palette.ink).mask(alignment: .leading) { Rectangle().frame(width: 3) }
                    }
                }
                .frame(width: 6, height: 6)
            }
        }
    }
}

/// Set by voice-check's renders: views that ImageRenderer cannot draw show their resting look instead.
private struct StillRenderKey: EnvironmentKey { static let defaultValue = false }

public extension EnvironmentValues {
    var stillRender: Bool {
        get { self[StillRenderKey.self] }
        set { self[StillRenderKey.self] = newValue }
    }
}
