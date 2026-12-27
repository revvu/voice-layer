import SwiftUI

/// The waveform of a take, as Voice's pill draws it (board V25), for an app to draw in its own colours and size
/// (board V26): `bars` round-ended bars, newest on the right, each as tall as its level. Its height is the frame's;
/// a bar is 15% of it at silence and 80% at full, so at the pill's 20 points it runs from 3 to 16.
/// The defaults are the pill's: nine cobalt bars, 2 wide and 2 apart.
public struct VoiceWaveform: View {
    public var levels: [Double]
    public var color: Color
    public var bars: Int
    public var barWidth: CGFloat
    public var spacing: CGFloat

    /// Voice's cobalt, #1F4FFF.
    public static let cobalt = Color(red: 0x1F / 255, green: 0x4F / 255, blue: 0xFF / 255)

    /// `levels` are 0 to 1, oldest first, as the level lines give them; only the newest `bars` are drawn, and bars
    /// with no level yet sit at silence on the left.
    public init(levels: [Double], color: Color = VoiceWaveform.cobalt, bars: Int = 9, barWidth: CGFloat = 2, spacing: CGFloat = 2) {
        self.levels = levels
        self.color = color
        self.bars = max(bars, 1)
        self.barWidth = barWidth
        self.spacing = spacing
    }

    /// Each bar's height as a share of the frame's, left to right.
    public static func heights(_ levels: [Double], bars: Int) -> [Double] {
        let bars = max(bars, 1)
        let newest = levels.suffix(bars)
        let shown = Array(repeating: 0.0, count: bars - newest.count) + newest
        return shown.map { 0.15 + 0.65 * min(max($0, 0), 1) }
    }

    public var body: some View {
        GeometryReader { geo in
            HStack(alignment: .center, spacing: spacing) {
                ForEach(Array(Self.heights(levels, bars: bars).enumerated()), id: \.offset) { _, share in
                    Capsule()
                        .fill(color)
                        .frame(width: barWidth, height: max(barWidth, geo.size.height * share))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
        }
        .frame(minWidth: CGFloat(max(bars, 1)) * barWidth + CGFloat(max(bars, 1) - 1) * spacing)
        .accessibilityLabel("Listening")
    }
}
