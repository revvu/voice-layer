import AppKit
import SwiftUI
import VoiceCore
import VoiceLayerKit

// Voice in the menu bar (V8 to V10, V14, V15, V18 and V19): the icon's four shapes, the menu's rows and the pill,
// for a conversation turn and for dictation.
// The menu bar item, the menu and the pill's panel are the Mac's own (NSStatusItem, NSMenu, NSPanel), owned by
// the app's delegate; this file holds only what the boards add, as pure values the tests reach.

/// The menu bar icon for a state (V9): circles centred in a 16 × 16 point box, in one colour.
/// What this is for: showing the conversation's state in the menu bar.
/// Why no library: the four shapes are Paper's exact values, and no SF Symbol has these proportions.
/// Frozen by MenuBarTests.
public struct MenuBarIcon: Equatable, Sendable {
    public struct Ring: Equatable, Sendable {
        public var radius: CGFloat
        public var stroke: CGFloat
    }

    /// The solid circle's radius.
    public var core: CGFloat
    /// The core's opacity: thinking is the one faint state, ink at 0x59 / 255, as in the window.
    public var coreAlpha: CGFloat
    public var ring: Ring?

    /// The side of the icon's box, in points.
    public static let side: CGFloat = 16

    public init(_ state: TurnState) {
        switch state {
        case .idle:
            self.init(core: 5, coreAlpha: 1, ring: nil)
        case .listening:
            self.init(core: 3, coreAlpha: 1, ring: Ring(radius: 6.25, stroke: 1.5))
        case .thinking:
            self.init(core: 3, coreAlpha: CGFloat(0x59) / 255, ring: nil)
        case .speaking:
            self.init(core: 4, coreAlpha: 1, ring: Ring(radius: 6.75, stroke: 2.5))
        }
    }

    init(core: CGFloat, coreAlpha: CGFloat, ring: Ring?) {
        self.core = core
        self.coreAlpha = coreAlpha
        self.ring = ring
    }

    /// A template image, so the system tints it for a light or a dark menu bar; only its alpha is read.
    @MainActor
    public var image: NSImage {
        let icon = self
        let side = Self.side
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            func circle(_ r: CGFloat) -> NSBezierPath {
                NSBezierPath(ovalIn: NSRect(x: side / 2 - r, y: side / 2 - r, width: r * 2, height: r * 2))
            }
            if let ring = icon.ring {
                let path = circle(ring.radius)
                path.lineWidth = ring.stroke
                NSColor.black.setStroke()
                path.stroke()
            }
            NSColor.black.withAlphaComponent(icon.coreAlpha).setFill()
            circle(icon.core).fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// One row of the menu (V10), as the system menu draws it.
public struct MenuRow: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// "Attached to Brindle" or "No app attached": never clickable.
        case attached
        case separator
        /// The "Model" section heading.
        case heading
        /// A model row; choosing it is the picker's own choice.
        case model(id: String)
        case openWindow
        case quit
    }

    public var kind: Kind
    public var title: String
    public var enabled: Bool
    public var checked: Bool
    /// The quiet text after the title: a row's state and the recommendations it holds.
    public var trailing: String?

    public init(_ kind: Kind, title: String = "", enabled: Bool = true, checked: Bool = false, trailing: String? = nil) {
        self.kind = kind
        self.title = title
        self.enabled = enabled
        self.checked = checked
        self.trailing = trailing
    }
}

/// The menu's rows, top to bottom (V10; the wording is V8's): the attached app, the models, Open Window, Quit Voice.
public enum MenuBarMenu {
    /// `attachedName` is the name of the app the next turn talks to (AppTurns.nextTurnApp), or nil for the plain
    /// conversation; levels 2 and 3 talk to no app, so they never show one. The model rows are the picker's: the same order, the same one
    /// chosen row, the same row-state rule and the same two recommendations, which are labels and never the check.
    public static func rows(picker: PickerData, level: Level, attachedName: String?) -> [MenuRow] {
        var rows = [MenuRow(.attached, title: attachedTitle(level: level, name: attachedName), enabled: false),
                    MenuRow(.separator),
                    MenuRow(.heading, title: "Model", enabled: false)]
        for m in picker.models {
            let state = picker.rowState(m)
            var trailing = RowText.recommended(m.id, picker.recommended)
            var enabled = true
            switch state {
            case .needsSetup: trailing.append("Needs setup"); enabled = false
            case .needsKey: trailing.append("Needs a key"); enabled = false
            case .ready, nil: break
            }
            rows.append(MenuRow(.model(id: m.id), title: m.name, enabled: enabled, checked: m.id == picker.chosenModel,
                                trailing: trailing.isEmpty ? nil : trailing.joined(separator: " · ")))
        }
        rows += [MenuRow(.separator), MenuRow(.openWindow, title: "Open Window"), MenuRow(.quit, title: "Quit Voice")]
        return rows
    }

    static func attachedTitle(level: Level, name: String?) -> String {
        guard level == .clickToTalk, let name else { return "No app attached" }
        return "Attached to \(name)"
    }
}

/// The pill shows from the tap that starts listening until the reply starts speaking (V14), window open or not:
/// while Voice listens and while it thinks, so it can show the app he just named. Hidden at rest and while
/// speaking. Waiting for speech at levels 2 and 3 is listening too, as in the window.
public func pillShown(_ state: TurnState) -> Bool { state == .listening || state == .thinking }

/// What the pill shows (V15, V19), as a function of the conversation's state, dictation's state and whether the
/// no-permission message is up. The name beside a conversation turn's shape is the active app's, read where it is
/// drawn.
public enum PillContent: Equatable, Sendable {
    case hidden
    /// A conversation turn listening or thinking: its shape and the active app's name (V15).
    case turn(TurnState)
    /// Dictation (V19, strips 1 and 2): the listening shape while he speaks, the thinking core while his words
    /// become text, and the word "Dictation" where the app's name goes.
    case dictation(TurnState)
    /// The no-permission message alone, with no shape (V19, strip 3).
    case message(String)
    /// An attached app's take (V25): the waveform and the app's name while it records, the thinking shape and the
    /// name while its words are written down.
    case take(TurnState, app: String)
    /// The reply of an app whose voice is off (V27): the app's name above the reply's words.
    case reply(app: String, text: String)

    /// Dictation wins while it is not at rest (the conversation is at rest then), then an app's take (only one of
    /// the three holds the microphone). The message shows once the words are copied, unless a conversation turn has
    /// started since; with dictation and takes at rest and no message the conversation's own rule decides, unchanged,
    /// and a voice-off reply shows where the pill would otherwise be hidden, or would show listening only because
    /// hands-free is `waiting` for speech (the icon still shows listening). An app that draws its own waveform
    /// (`voice listen --levels`) has no pill for its take.
    public init(conversation: TurnState, dictation: DictationState, notice: Bool,
                take: Attach.Take = .idle, takeApp: String? = nil, appDrawsWaveform: Bool = false,
                reply: Conversation.ShownReply? = nil, waiting: Bool = false) {
        switch dictation {
        case .recording: self = .dictation(.listening)
        case .writing: self = .dictation(.thinking)
        case .idle:
            if take != .idle, let takeApp {
                self = appDrawsWaveform ? .hidden : .take(take == .recording ? .listening : .thinking, app: takeApp)
            } else if pillShown(conversation), !(waiting && reply != nil) {
                self = .turn(conversation)
            } else if notice {
                self = .message(ListeningPill.copiedMessage)
            } else if let reply {
                self = .reply(app: reply.app, text: reply.text)
            } else {
                self = .hidden
            }
        }
    }

    /// The shape the pill draws, or nil for none. A take's recording draws its waveform, not a shape.
    public var shape: TurnState? {
        switch self {
        case .turn(let s), .dictation(let s): return s
        case .take(let s, _): return s == .thinking ? .thinking : nil
        case .hidden, .message, .reply: return nil
        }
    }
}

/// The state whose shape the menu bar icon shows (V18: no new shape): V9's listening shape while he dictates, its
/// thinking shape while his words become text, and otherwise the conversation's own, so the icon is at rest while
/// the no-permission message shows.
/// An app's take shows the same two shapes as dictation, with or without its pill.
public func menuBarState(conversation: TurnState, dictation: DictationState, take: Attach.Take = .idle) -> TurnState {
    switch (dictation, take) {
    case (.recording, _), (.idle, .recording): return .listening
    case (.writing, _), (.idle, .writing): return .thinking
    case (.idle, .idle): return conversation
    }
}

/// What Voice shows in the menu bar at one moment: the icon's state and the pill. The app's delegate follows this
/// one value, so the icon and the pill cannot disagree.
public struct MenuBarShown: Equatable, Sendable {
    public var icon: TurnState
    public var pill: PillContent

    public init(conversation: TurnState = .idle, dictation: DictationState = .idle, notice: Bool = false,
                take: Attach.Take = .idle, takeApp: String? = nil, appDrawsWaveform: Bool = false,
                reply: Conversation.ShownReply? = nil, waiting: Bool = false) {
        icon = menuBarState(conversation: conversation, dictation: dictation, take: take)
        pill = PillContent(conversation: conversation, dictation: dictation, notice: notice, take: take,
                           takeApp: takeApp, appDrawsWaveform: appDrawsWaveform, reply: reply, waiting: waiting)
    }
}

/// The listening pill (V15): a white capsule holding the window's listening or thinking shape at small size and,
/// after it, the name of the app the next turn talks to; the shape alone for the plain conversation.
/// What this is for: showing that Voice listens, and to which app, while its window is closed or covered.
/// Why no library: it is a capsule around the window's own shape; the panel it floats in is the Mac's NSPanel.
/// Frozen by MenuBarTests.
public struct ListeningPill: View {
    let state: TurnState
    let level: Double
    let appName: String?
    /// Text drawn alone, with no shape: the no-permission message (V19, strip 3).
    let message: String?
    /// An app's take recording: its levels, drawn as the waveform in the shape's slot (V25).
    let waveform: [Double]?
    /// A voice-off reply's words, under the app's name (V27).
    let reply: String?
    let animated: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The capsule with no name, in points: 20 for the shape, 16 of padding and 1 of border each side; 32 tall.
    public static let size = CGSize(width: 54, height: 32)
    /// The widest the capsule grows with a name; a longer name is cut short with an ellipsis.
    public static let maxWidth: CGFloat = 320
    /// The capsule's top sits this far below the menu bar's bottom.
    public static let gap: CGFloat = 8
    /// The shape's slot, the same for listening and thinking, so the name does not move when the state changes.
    static let slot: CGFloat = 20
    /// With a name: the 1 of border and 10 of padding before the slot, 8 between slot and name, 14 of padding and
    /// the 1 of border after the name.
    static let named = (leading: CGFloat(11), gap: CGFloat(8), trailing: CGFloat(15))
    /// The window's core, 112 across, is 12 across here.
    static let scale: CGFloat = 12.0 / 112
    /// Fixed wording (V18): the word in the name's place while he dictates, and the no-permission message.
    public static let dictationName = "Dictation"
    public static let copiedMessage = "Copied · allow typing in Settings"
    /// The message alone: the 1 of border and 14 of padding each side, the name's own right padding.
    static let messagePadding: CGFloat = 15

    /// `state` is listening or thinking (any other draws as listening); `appName` nil is the plain conversation.
    public init(state: TurnState = .listening, level: Double, appName: String? = nil, animated: Bool = true) {
        self.state = state == .thinking ? .thinking : .listening
        self.level = level
        self.appName = appName
        self.message = nil
        self.waveform = nil
        self.reply = nil
        self.animated = animated
    }

    /// The pill for what it shows: a conversation turn names `appName`, dictation says "Dictation", and the
    /// message is drawn alone. Hidden draws as the plain listening pill; its panel is not on screen then.
    /// An app's take names its own app and, recording, draws `levels` as its waveform.
    public init(content: PillContent, level: Double, appName: String?, levels: [Double] = [], animated: Bool = true) {
        self.state = content.shape == .thinking ? .thinking : .listening
        self.level = level
        self.animated = animated
        var waveform: [Double]?, reply: String?
        switch content {
        case .turn, .hidden: (self.appName, self.message) = (appName, nil)
        case .dictation: (self.appName, self.message) = (Self.dictationName, nil)
        case .message(let text): (self.appName, self.message) = (nil, text)
        case .take(let s, let app):
            (self.appName, self.message) = (app, nil)
            if s == .listening { waveform = levels }
        case .reply(let app, let text):
            (self.appName, self.message) = (app, nil)
            reply = text
        }
        (self.waveform, self.reply) = (waveform, reply)
    }

    /// The reply pill (V27): at most this wide, padded 8 above and below and 14 at the sides, its corners 16, its
    /// words at most three lines.
    public static let replyMaxWidth: CGFloat = 480
    static let replyPadding = (vertical: CGFloat(8), horizontal: CGFloat(14))
    static let replyRadius: CGFloat = 16
    static let replyLines = 3
    /// The tallest reply pill: border, padding, the name's 16, 2 between, three lines of 18, padding, border.
    public static let replyMaxHeight: CGFloat = 1 + 8 + 16 + 2 + 18 * 3 + 8 + 1

    /// The window's geometry for the state at the pill's scale: no second formula. Thinking is the window's core
    /// at phase 0 of its calm cycle (96 across there, 10.29 here), still.
    static func geometry(state: TurnState = .listening, level: Double, reduceMotion: Bool) -> Stage.Geometry {
        var g = Stage.geometry(state: state, level: level, breathe: false, reduceMotion: reduceMotion)
        g.core *= scale
        g.halo *= scale
        return g
    }

    public var body: some View {
        if let reply { replyBody(reply) } else { capsuleBody }
    }

    private func replyBody(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let appName {
                Text(appName).type(12, lineHeight: 16).foregroundStyle(Palette.textGrey).lineLimit(1)
            }
            Text(text)
                .type(13, lineHeight: 18)
                .foregroundStyle(Palette.ink)
                .lineLimit(Self.replyLines)
                // A reply too long for the pill keeps its end, where a question to him comes; the window has it all.
                .truncationMode(.head)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Self.replyPadding.vertical + 1)
        .padding(.horizontal, Self.replyPadding.horizontal + 1)
        .frame(maxWidth: Self.replyMaxWidth, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            RoundedRectangle(cornerRadius: Self.replyRadius).fill(Palette.ground)
                .shadow(color: Palette.ink.opacity(Double(0x1F) / 255), radius: 8, x: 0, y: 4)
        }
        .overlay { RoundedRectangle(cornerRadius: Self.replyRadius).strokeBorder(Palette.hairline, lineWidth: 1) }
    }

    private var capsuleBody: some View {
        let g = Self.geometry(state: state, level: level, reduceMotion: reduceMotion)
        return HStack(spacing: Self.named.gap) {
            if let message {
                Text(message)
                    .type(13, lineHeight: 16)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else {
                Group {
                    if let waveform {
                        VoiceWaveform(levels: waveform, color: Palette.cobalt, bars: Attach.pillBars)
                    } else {
                        ZStack {
                            Circle().fill(g.haloColor).frame(width: g.halo, height: g.halo)
                            Circle().fill(g.coreColor).frame(width: g.core, height: g.core)
                        }
                    }
                }
                // The slot keeps the board's size: a loud level grows the halo inside the padding, never the pill.
                .frame(width: Self.slot + (waveform == nil ? 0 : Self.waveformExtra), height: Self.slot)
                if let appName {
                    Text(appName)
                        .type(13, lineHeight: 16)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .padding(.leading, message != nil ? Self.messagePadding : appName == nil ? (Self.size.width - Self.slot) / 2 : Self.named.leading)
        .padding(.trailing, message != nil ? Self.messagePadding : appName == nil ? (Self.size.width - Self.slot) / 2 : Self.named.trailing)
        // No wider than its content; the panel it sits in proposes at most `maxWidth`, where a long name is cut.
        .frame(height: Self.size.height)
        .animation(animated ? Stage.levelAnimation : nil, value: level)
        .background {
            // #1111111F 0 4 16: ink at 0x1F / 255, 4 down, 16 blur (CSS blur radius is twice SwiftUI's).
            Capsule().fill(Palette.ground)
                .shadow(color: Palette.ink.opacity(Double(0x1F) / 255), radius: 8, x: 0, y: 4)
        }
        .overlay { Capsule().strokeBorder(Palette.hairline, lineWidth: 1) }
    }

    /// Nine bars 2 wide and 2 apart are 34 across: the waveform's slot is wider than the shape's by this.
    static let waveformExtra: CGFloat = CGFloat(Attach.pillBars * 2 + (Attach.pillBars - 1) * 2) - 20

    /// The clear margin the pill's panel leaves around the capsule, so its shadow is not clipped.
    public static let margin: CGFloat = 24

    /// The pill's panel on a screen, in AppKit's bottom-left coordinates: centred and wide enough for the widest
    /// capsule, which the view centres in it, the capsule's top `gap` below the menu bar's bottom. While the bar is
    /// shown the visible frame ends at its bottom; while it hides itself the visible frame reaches the screen's top, and the bar's height is the larger of the notch's inset and the
    /// status bar's thickness (on a Mac with a notch the bar is taller than the thickness).
    /// A reply's panel is wide and tall enough for the largest reply pill; the view sits at its top.
    public static func panelFrame(screen: CGRect, visible: CGRect, safeTop: CGFloat, thickness: CGFloat,
                                  content: PillContent = .hidden) -> CGRect {
        let barBottom = visible.maxY < screen.maxY ? visible.maxY : screen.maxY - max(safeTop, thickness)
        var inner = CGSize(width: maxWidth, height: size.height)
        if case .reply = content { inner = CGSize(width: replyMaxWidth, height: replyMaxHeight) }
        let w = inner.width + margin * 2, h = inner.height + margin * 2
        return CGRect(x: (screen.midX - w / 2).rounded(), y: barBottom - gap - inner.height - margin, width: w, height: h)
    }
}
