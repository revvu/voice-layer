import SwiftUI

/// How a person may type in an app's VoicePill (board V29): one setting per app.
public enum VoiceInput: String, CaseIterable, Sendable {
    /// Voice only: the waveform and the app's name, nothing to tap.
    case none
    /// The waveform and a keyboard button, which opens a one-line field.
    case tucked
    /// A field that is always open and grows to four lines.
    case long
}

/// What a VoicePill shows and what its one button does, apart from the drawing (boards V29 and V30).
struct VoicePillModel: Equatable {
    enum Content: Equatable { case waveform, thinking, field }
    enum Button: Equatable { case talk, send, type }
    enum Effect: Equatable { case start, stop, send(String) }

    let input: VoiceInput
    var draft = ""
    /// The person opened tucked's field. It stays set through a take the app starts by its own input, so a draft
    /// typed before the take is back on screen after it.
    var opened = false

    init(input: VoiceInput) { self.input = input }

    var words: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    func content(_ listen: VoiceListen.State) -> Content {
        if listen == .recording { return .waveform }
        switch input {
        case .none: return listen == .writing ? .thinking : .waveform
        case .tucked: return opened ? .field : listen == .writing ? .thinking : .waveform
        case .long: return .field
        }
    }

    func button(_ listen: VoiceListen.State) -> Button? {
        guard input != .none else { return nil }
        guard content(listen) == .field else { return .type }
        return words.isEmpty ? .talk : .send
    }

    mutating func press(_ listen: VoiceListen.State) -> Effect? {
        switch button(listen) {
        case .type:
            opened = true
            return listen == .recording ? .stop : nil
        case .talk:
            draft = ""
            opened = false
            return listen == .ready ? .start : nil
        case .send: return send()
        case nil: return nil
        }
    }

    /// The field stays open once its words are sent, empty, with the mic back in the button's place.
    mutating func send() -> Effect? {
        let words = words
        guard !words.isEmpty else { return nil }
        draft = ""
        return .send(words)
    }
}

/// Voice's pill for an app to place in its own window: the waveform of its takes and, as `input` says, a small place
/// to type while the microphone is off (boards V29 and V30). 32 tall, until long text wraps.
///
/// Typed words reach `onSend`; spoken ones reach the listen's `onFinal`, as without the pill.
public struct VoicePill: View {
    /// The pill's colours and measures; the defaults are Voice's own.
    public struct Style {
        /// The waveform, the caret and the send button.
        public var color = VoiceWaveform.cobalt
        public var ground = Color.white
        public var border = Color(white: 0xEE / 255)
        public var shadow = Color(white: 0x11 / 255, opacity: 0x1F / 255)
        public var text = Color(white: 0x11 / 255)
        public var placeholder = Color(white: 0x76 / 255)
        /// The mic and keyboard buttons' fill, and the icon on it.
        public var button = Color(white: 0xF1 / 255)
        public var icon = Color(white: 0x11 / 255)
        public var sendIcon = Color.white
        public var waveformHeight: CGFloat = 20
        /// The width with a field open; nil is 240 for tucked and 280 for long.
        public var fieldWidth: CGFloat?
        public init() {}
    }

    static let height: CGFloat = 32
    static let smallBars = 9

    private let listen: VoiceListen
    private let style: Style
    private let onSend: (String) -> Void
    @State private var model: VoicePillModel
    @FocusState private var focused: Bool
    @State private var selection: TextSelection?

    /// `listen` is the app's own, opened by the app. The pill raises its `keep` to the bars it draws.
    /// `input` is read once, when the pill first appears.
    public init(_ listen: VoiceListen, input: VoiceInput, style: Style = Style(), onSend: @escaping (String) -> Void = { _ in }) {
        self.init(listen, input: input, draft: "", opened: false, style: style, onSend: onSend)
    }

    /// A pill drawn mid-use, for voice-check's renders; marked as `VoiceListen.init(app:drawn:levels:)` is.
    @_spi(VoiceCheck) public init(_ listen: VoiceListen, input: VoiceInput, draft: String, opened: Bool, style: Style = Style(),
                                  onSend: @escaping (String) -> Void = { _ in }) {
        var model = VoicePillModel(input: input)
        model.draft = draft
        model.opened = opened
        self.listen = listen
        self.style = style
        self.onSend = onSend
        _model = State(initialValue: model)
    }

    private var width: CGFloat { style.fieldWidth ?? (model.input == .long ? 280 : 240) }

    /// As many bars, 2 wide and 2 apart, as fit beside long's button.
    private var bars: Int {
        model.input == .long ? max(Int((width - 2 - 12 - 8 - 20 - 6 + 2) / 4), 1) : Self.smallBars
    }

    public var body: some View {
        let content = model.content(listen.state)
        HStack(alignment: .bottom, spacing: 8) {
            Group {
                switch content {
                case .waveform: waveform
                case .thinking: thinking
                case .field: field
                }
            }
            .frame(minHeight: 20)
            .frame(maxWidth: content == .field || model.input == .long ? .infinity : nil, alignment: .leading)
            if model.input == .none {
                Text(listen.app)
                    .font(.system(size: 13))
                    .foregroundStyle(style.text)
                    .lineLimit(1)
                    .frame(height: 20)
            }
            if let button = model.button(listen.state) { slot(button) }
        }
        .padding(.leading, content == .field || model.input == .long ? 13 : 11)
        .padding(.trailing, model.input == .none ? 15 : 7)
        .padding(.vertical, 6)
        .frame(width: content == .field || model.input == .long ? width : nil)
        // Voice only hugs its name and cuts it short where the app gives less room.
        .fixedSize(horizontal: model.input != .none, vertical: true)
        .background {
            RoundedRectangle(cornerRadius: Self.height / 2, style: .circular).fill(style.ground)
                .shadow(color: style.shadow, radius: 8, y: 4)
        }
        .overlay { RoundedRectangle(cornerRadius: Self.height / 2, style: .circular).strokeBorder(style.border, lineWidth: 1) }
        .onAppear { listen.keep = max(listen.keep, bars) }
    }

    private var waveform: some View {
        VoiceWaveform(levels: listen.state == .recording ? listen.levels : [], color: style.color, bars: bars)
            .frame(width: CGFloat(bars * 4 - 2), height: style.waveformHeight)
            .frame(height: 20)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(listen.state == .recording ? "Listening" : "Microphone off")
    }

    /// The take's words are being written down: the thinking core of Voice's own pill (board V25).
    private var thinking: some View {
        Circle()
            .fill(style.text.opacity(0x59 / 255))
            .frame(width: 10.29, height: 10.29)
            .frame(width: model.input == .none ? 20 : 34, height: 20)
            .accessibilityElement()
            .accessibilityLabel("Writing down")
    }

    private var field: some View {
        let label = "Message to \(listen.app)"
        return Group {
            if model.input == .long {
                LongTextField(text: $model.draft, color: style.text, caret: style.color, focuses: model.opened, label: label) { run(model.send()) }
                    .padding(.vertical, 1)
            } else {
                TextField("", text: $model.draft, selection: $selection)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(style.text)
                    .tint(style.color)
                    .focused($focused)
                    .onSubmit { run(model.send()) }
                    .onAppear { focused = true }
                    // Taking the keyboard selects a draft that is back after a take, and the next key would replace it.
                    .onChange(of: focused) { if focused { selection = TextSelection(insertionPoint: model.draft.endIndex) } }
                    .accessibilityLabel(label)
            }
        }
        // Not the text field's own prompt: that one loses its colour once the field gives up the keyboard.
        .overlay(alignment: .leading) {
            if model.draft.isEmpty {
                Text("\(model.input == .long ? "Ask" : "Type to") \(listen.app)")
                    .font(.system(size: 13))
                    .foregroundStyle(style.placeholder)
                    .lineLimit(1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func slot(_ button: VoicePillModel.Button) -> some View {
        Button { run(model.press(listen.state)) } label: {
            PillIcon(button: button)
                .stroke(button == .send ? style.sendIcon : style.icon, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                .frame(width: 14, height: 14)
                .frame(width: 20, height: 20)
                .background(Circle().fill(button == .send ? style.color : style.button))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        // In tucked the mic also closes the field, so it stays on when Voice is away; long's would do nothing.
        .disabled(button == .talk && model.input == .long && listen.state != .ready)
        .accessibilityLabel(button == .talk ? "Talk" : button == .send ? "Send" : "Type")
    }

    private func run(_ effect: VoicePillModel.Effect?) {
        switch effect {
        case .start: listen.start()
        case .stop: listen.stop()
        case .send(let words): onSend(words)
        case nil: break
        }
    }
}

/// The three faces of the pill's button, from board V30's 14 × 14 icons.
/// Not SF Symbols: theirs differ from the board's in weight and proportion.
private struct PillIcon: Shape {
    let button: VoicePillModel.Button

    func path(in rect: CGRect) -> Path {
        var p = Path()
        switch button {
        case .talk:
            p.addRoundedRect(in: CGRect(x: 5.25, y: 1.75, width: 3.5, height: 6.5), cornerSize: CGSize(width: 1.75, height: 1.75))
            p.move(to: CGPoint(x: 3.5, y: 6.5))
            p.addArc(center: CGPoint(x: 7, y: 6.5), radius: 3.5, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
            p.move(to: CGPoint(x: 7, y: 10))
            p.addLine(to: CGPoint(x: 7, y: 12.25))
        case .send:
            p.move(to: CGPoint(x: 7, y: 11.25))
            p.addLine(to: CGPoint(x: 7, y: 3))
            p.move(to: CGPoint(x: 3.5, y: 6.25))
            p.addLine(to: CGPoint(x: 7, y: 2.75))
            p.addLine(to: CGPoint(x: 10.5, y: 6.25))
        case .type:
            p.addRoundedRect(in: CGRect(x: 1.5, y: 3.5, width: 11, height: 7), cornerSize: CGSize(width: 1.5, height: 1.5))
            for x in [4.0, 6, 8, 10] {
                p.move(to: CGPoint(x: x, y: 6))
                p.addLine(to: CGPoint(x: x + 0.01, y: 6))
            }
            p.move(to: CGPoint(x: 4.75, y: 8.25))
            p.addLine(to: CGPoint(x: 9.25, y: 8.25))
        }
        return p.offsetBy(dx: rect.minX, dy: rect.minY)
    }
}
