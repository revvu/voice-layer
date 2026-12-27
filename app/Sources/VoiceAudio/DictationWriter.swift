import AppKit
import CoreGraphics
import VoiceCore

/// Writes a dictation's words where the cursor is: keystrokes that carry the text (TextInserter, OpenSuperWhisper's
/// way), which the Mac delivers to the field that has the keyboard focus. It reads nothing about that field or the
/// screen, and the clipboard is touched only when the Mac has not allowed Voice to send keystrokes: then the words
/// go there instead, so they are never lost, and the Mac's own prompt for the permission opens, once per launch.
/// What this is for: the one decision between typing and the clipboard.
/// Why no library: the typing is the copied TextInserter; this is the permission check around it.
/// Frozen by DictationAudioTests.
@MainActor
public final class DictationWriter {
    /// Whether the Mac lets Voice post keystrokes to other apps (Privacy & Security, Accessibility).
    var mayType: () -> Bool = { CGPreflightPostEventAccess() }
    /// The Mac's own prompt for that permission.
    var askToType: () -> Void = { _ = CGRequestPostEventAccess() }
    var copy: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    var post: (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }
    private var asked = false

    public init() {}

    public func write(_ text: String) -> Dictation.Delivery {
        guard mayType() else {
            copy(text)
            if !asked {
                asked = true
                askToType()
            }
            return .copied
        }
        TextInserter.type(text, post: post)
        return .typed
    }
}
