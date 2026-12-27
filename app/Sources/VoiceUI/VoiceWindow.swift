import SwiftUI
import VoiceCore

/// The controls block at the bottom of the window.
public enum WindowControls: Equatable {
    /// Level 1: the Talk / Stop button (V1 to V4).
    case talk
    /// Levels 2 and 3: the pause control and its label (V5), Paused when the microphone is off. `wake` is the
    /// prototype wake mode, given at level 2 only: the label names it (V22).
    case handsFree(paused: Bool, wake: AppTurns.WakeMode? = nil)

    /// The label under the pause control; nil for level 1, which has none.
    public var label: String? {
        guard case .handsFree(let paused, let wake) = self else { return nil }
        return WakeSigns.label(paused: paused, wake: wake)
    }
}

/// The hands-free window's two wake signs, in V21's fixed wording.
public enum WakeSigns {
    /// The hands-free label: Paused, or Hands-free naming the wake mode that is on (V22).
    public static func label(paused: Bool, wake: AppTurns.WakeMode?) -> String {
        if paused { return "Paused" }
        switch wake {
        case nil: return "Hands-free"
        case .name: return "Hands-free · wakes on a name"
        case .jev: return "Hands-free · wakes when spoken to"
        }
    }

    /// The line under the model control after the wake mode dropped a segment with words (V23).
    public static let dropped = "Last turn didn't wake Voice"
}

/// The window's content, 420 × 560: the model control, the shape, and the controls (V1 to V5), and one quiet
/// line under the model control when there is one: the name of the app this turn talks to (V7), or at level 2
/// that the last turn didn't wake Voice (V23). A voice-off app's reply shows its words under the shape (V27).
public struct VoiceWindow<Picker: View>: View {
    let state: TurnState
    let level: Double
    let modelName: String
    let line: String?
    /// The words of a voice-off reply, shown while the conversation shows them (Conversation.shownReply).
    let reply: String?
    let controls: WindowControls
    /// False for a still picture (voice-check's renders): nothing moves, and the reply's scroll is drawn at rest.
    let animated: Bool
    let onPress: () -> Void
    @Binding var pickerOpen: Bool
    let picker: () -> Picker

    public init(state: TurnState, level: Double, modelName: String, line: String? = nil, reply: String? = nil,
                controls: WindowControls = .talk, animated: Bool = true,
                pickerOpen: Binding<Bool>, onPress: @escaping () -> Void, @ViewBuilder picker: @escaping () -> Picker) {
        self.state = state
        self.level = level
        self.modelName = modelName
        self.line = line
        self.reply = reply
        self.controls = controls
        self.animated = animated
        self._pickerOpen = pickerOpen
        self.onPress = onPress
        self.picker = picker
    }

    public var body: some View {
        VStack(spacing: 0) {
            ModelControl(name: modelName) { pickerOpen.toggle() }
                .popover(isPresented: $pickerOpen, arrowEdge: .bottom) { picker() }
                .frame(maxWidth: .infinity)
                .overlay(alignment: .top) {
                    // V7's app-line (V23's drop line): 36 below the header's top (6 under the control), out of the
                    // layout's flow, so the stage and the controls stay where V1 draws them.
                    if let line {
                        Text(line)
                            .type(13, lineHeight: 16)
                            .foregroundStyle(Palette.textGrey)
                            .lineLimit(1)
                            .offset(y: 36)
                    }
                }
            Spacer(minLength: 0)
            Stage(state: state, level: level, animated: animated)
            Spacer(minLength: 0)
            Group {
                switch controls {
                case .talk: TalkButton(talk: state == .idle, action: onPress)
                case .handsFree(let paused, _): HandsFreeControl(label: controls.label ?? "", paused: paused, action: onPress)
                }
            }
            .frame(width: 380, height: 96)
        }
        .padding(.top, 16)
        .padding(.bottom, 40)
        .padding(.horizontal, 20)
        .frame(width: 420, height: 560)
        .overlay(alignment: .top) {
            // V27: 316 below the window's top, under the shape's 280-point stage, out of the layout's flow; two lines
            // tall. A longer reply scrolls, resting on its end, where a reply's question to him comes.
            if let reply, animated {
                ScrollView(.vertical) { ReplyText(text: reply) }
                    .defaultScrollAnchor(.bottom)
                    .frame(width: 340, height: 36)
                    .offset(y: 316)
            } else if let reply {
                // ImageRenderer draws a ScrollView's content as nothing; this is the scroll as it rests, on its end.
                ReplyText(text: reply)
                    .frame(width: 340, height: 36, alignment: .bottom)
                    .clipped()
                    .offset(y: 316)
            }
        }
        .background(Palette.ground)
    }
}

/// The capsule at the top that names the model and opens the picker.
struct ModelControl: View {
    let name: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(name)
                    .type(13, .medium, lineHeight: 16)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Chevron()
                    .stroke(Palette.textGrey, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .frame(width: 10, height: 10)
            }
            .padding(.leading, 12)
            .padding(.trailing, 10)
            .frame(height: 30)
            .background(Capsule().fill(Palette.controlFill))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The down chevron of the model control: M2 3.75 L5 6.75 L8 3.75 in a 10 × 10 box.
struct Chevron: Shape {
    func path(in r: CGRect) -> Path {
        let s = r.width / 10
        var p = Path()
        p.move(to: CGPoint(x: r.minX + 2 * s, y: r.minY + 3.75 * s))
        p.addLine(to: CGPoint(x: r.minX + 5 * s, y: r.minY + 6.75 * s))
        p.addLine(to: CGPoint(x: r.minX + 8 * s, y: r.minY + 3.75 * s))
        return p
    }
}

/// Talk (cobalt) or Stop (white with an ink ring), 76 across. The label swaps at once; fill and border ease.
struct TalkButton: View {
    let talk: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(talk ? Palette.cobalt : Palette.ground)
                Circle().strokeBorder(talk ? Palette.cobalt : Palette.ink, lineWidth: 1.5)
                Text(talk ? "Talk" : "Stop")
                    .type(15, .semibold, lineHeight: 20)
                    .foregroundStyle(talk ? Color.white : Palette.ink)
                    .animation(nil, value: talk)
            }
            .frame(width: 76, height: 76)
            .contentShape(Circle())
            .animation(.easeOut(duration: 0.2), value: talk)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.space, modifiers: [])
    }
}

/// The pause control (V5): a 44-across button in the control fill with a 14-point pause or play icon, and the
/// Hands-free or Paused label below (WakeSigns.label), 10 apart, centred in the controls block.
struct HandsFreeControl: View {
    let label: String
    let paused: Bool
    let action: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            Button(action: action) {
                ZStack {
                    Circle().fill(Palette.controlFill)
                    Image(systemName: paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.ink)
                }
                .frame(width: 44, height: 44)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.space, modifiers: [])
            Text(label)
                .type(13, lineHeight: 16)
                .foregroundStyle(Palette.textGrey)
        }
    }
}

/// The shape: a core in front of a halo, in a 280 × 280 stage, driven by the state and one level (V0's motion table).
struct Stage: View {
    let state: TurnState
    let level: Double
    let animated: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false

    var body: some View {
        let g = Self.geometry(state: state, level: level, breathe: breathe, reduceMotion: reduceMotion)
        ZStack {
            Circle().fill(g.haloColor).frame(width: g.halo, height: g.halo)
            Circle().fill(g.coreColor).frame(width: g.core, height: g.core)
        }
        .frame(width: 280, height: 280)
        .animation(animated ? Self.levelAnimation : nil, value: level)
        .onChange(of: state, initial: true) { _, s in
            guard animated else { return }
            breathe = false
            if s == .thinking {
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { breathe = true }
            }
        }
    }

    /// A level change (V0's motion table); the listening pill moves with the same one.
    static let levelAnimation = Animation.easeOut(duration: 0.12)

    struct Geometry {
        var core: CGFloat
        var coreColor: Color
        var halo: CGFloat
        var haloColor: Color
    }

    static func geometry(state: TurnState, level: Double, breathe: Bool, reduceMotion: Bool) -> Geometry {
        let l = min(max(level, 0), 1)
        switch state {
        case .idle:
            return Geometry(core: 112, coreColor: Palette.ink, halo: 112, haloColor: .clear)
        case .listening:
            if reduceMotion {
                return Geometry(core: 112, coreColor: Palette.cobalt, halo: 160, haloColor: Palette.cobalt.opacity(0.06 + 0.16 * l))
            }
            // #1F4FFF24: cobalt at 0x24 / 255.
            return Geometry(core: 112, coreColor: Palette.cobalt, halo: 112 + 120 * l, haloColor: Palette.cobalt.opacity(Double(0x24) / 255))
        case .thinking:
            if reduceMotion {
                return Geometry(core: 104, coreColor: Palette.ink.opacity(breathe ? 0.45 : 0.25), halo: 104, haloColor: .clear)
            }
            let d: CGFloat = breathe ? 112 : 96
            // #11111159: ink at 0x59 / 255.
            return Geometry(core: d, coreColor: Palette.ink.opacity(Double(0x59) / 255), halo: d, haloColor: .clear)
        case .speaking:
            if reduceMotion {
                return Geometry(core: 112, coreColor: Palette.ink, halo: 152, haloColor: Palette.ink.opacity(0.04 + 0.12 * l))
            }
            let core = 96 + 64 * l
            // #1111111A: ink at 0x1A / 255.
            return Geometry(core: core, coreColor: Palette.ink, halo: core + 40, haloColor: Palette.ink.opacity(Double(0x1A) / 255))
        }
    }
}

/// The animation for a change of state (V0's transitions table, levels 1 to 3), or a 0.2 s cross-fade with Reduce Motion.
public func stateAnimation(from a: TurnState, to b: TurnState, interrupted: Bool = false, reduceMotion: Bool) -> Animation {
    if reduceMotion { return .linear(duration: 0.2) }
    // Interruption, level 3 only: he starts talking while it speaks (or thinks), and it cuts to Listening.
    if interrupted, b == .listening { return .easeOut(duration: 0.12) }
    switch (a, b) {
    case (.idle, .listening): return .easeOut(duration: 0.2)
    case (.listening, .thinking): return .easeInOut(duration: 0.25)
    case (.thinking, .speaking): return .easeOut(duration: 0.2)
    case (_, .idle), (.speaking, .listening): return .easeInOut(duration: 0.3)
    default: return .easeInOut(duration: 0.25)
    }
}

/// A voice-off reply's words as the window sets them, whole: the scroll the window shows them in.
public struct ReplyText: View {
    let text: String
    public init(text: String) { self.text = text }
    public var body: some View {
        Text(text)
            .type(13, lineHeight: 18)
            .foregroundStyle(Palette.ink)
            .multilineTextAlignment(.center)
            .frame(width: 340)
            .fixedSize(horizontal: false, vertical: true)
    }
}
