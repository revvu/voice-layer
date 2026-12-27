import AppKit
import SwiftUI

/// The boards' palette and type, from design/styles (V0's brief).
public enum Palette {
    public static let ground = Color(hex: 0xFFFFFF)
    public static let ink = Color(hex: 0x111111)
    public static let cobalt = Color(hex: 0x1F4FFF)
    public static let textGrey = Color(hex: 0x6B6B6B)
    public static let darkGrey = Color(hex: 0x4A4A4A)
    public static let placeholder = Color(hex: 0x8A8A8A)
    public static let controlFill = Color(hex: 0xF4F4F4)
    public static let hairline = Color(hex: 0xEEEEEE)
    public static let ring = Color(hex: 0xC4C4C4)
    public static let emptyDot = Color(hex: 0xD9D9D9)
    public static let disabled = Color(hex: 0xB0B0B0)
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

extension View {
    /// Text at the boards' size, weight and line height (CSS line height: the extra space split above and below).
    func type(_ size: CGFloat, _ weight: Font.Weight = .regular, lineHeight: CGFloat) -> some View {
        let font = NSFont.systemFont(ofSize: size, weight: weight.nsWeight)
        // The line Core Text lays out, which is taller than ascender + descender + leading.
        let line = NSLayoutManager().defaultLineHeight(for: font)
        let extra = max(lineHeight - line, 0)
        return self.font(.system(size: size, weight: weight))
            .lineSpacing(extra)
            .padding(.vertical, extra / 2)
    }
}

extension Font.Weight {
    var nsWeight: NSFont.Weight {
        switch self {
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        default: return .regular
        }
    }
}

/// A section heading: 12/16 semibold uppercase, tracking 0.06em, text grey.
struct Heading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .type(12, .semibold, lineHeight: 16)
            .tracking(12 * 0.06)
            .foregroundStyle(Palette.textGrey)
    }
}

/// The picker's radio: an empty ring, or cobalt with a white dot when chosen; a disabled row's ring is lighter.
struct Radio: View {
    let chosen: Bool
    var disabled = false
    var body: some View {
        ZStack {
            if chosen {
                Circle().fill(Palette.cobalt)
                Circle().fill(Color.white).frame(width: 6, height: 6)
            } else {
                Circle().strokeBorder(disabled ? Palette.emptyDot : Palette.ring, lineWidth: 1.5)
            }
        }
        .frame(width: 16, height: 16)
    }
}

/// Every control in Voice's window takes the click as a Button. Voice never becomes the app in front, so the picker's
/// popover is a window that is not key when he clicks it, and SwiftUI takes that first click (acceptsFirstMouse) only
/// over a Button: over a tap gesture it only makes the window key, and the row does nothing. The plain style draws the
/// row as it is. WindowClickTests freezes it for the Level row, a model row and an option row.
extension View {
    func clickable(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { contentShape(Rectangle()) }
            .buttonStyle(.plain)
    }
}
