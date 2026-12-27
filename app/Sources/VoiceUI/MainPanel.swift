import AppKit
import SwiftUI

/// Voice's one window: a panel that floats above the app in front and never takes its place there.
/// The app builds it here, and WindowClickTests clicks the same panel, so a test sees the window the app shows.
public enum MainPanel {
    public static func make<Content: View>(_ content: Content) -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 560),
                            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Voice"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true  // the picker's key field can still take typing
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.contentView = NSHostingView(rootView: content)
        return panel
    }
}
