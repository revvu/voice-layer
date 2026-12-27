import AppKit
import SwiftUI

/// Long text's field: one line that grows to four of 13/18, then scrolls. Return sends, Shift-Return breaks the line.
/// Why not SwiftUI's TextField(axis: .vertical): it submits on Shift-Return too, before onKeyPress sees the key, and
/// ignores the line height. Frozen by VoicePillTests.
struct LongTextField: NSViewRepresentable {
    @Binding var text: String
    let color: Color
    let caret: Color
    /// Takes the keyboard when it comes on screen.
    let focuses: Bool
    let label: String
    let onReturn: () -> Void

    static let lineHeight: CGFloat = 18
    static let maxLines = 4

    final class TextView: NSTextView {
        var onReturn: () -> Void = {}
        var focuses = false

        override func keyDown(with event: NSEvent) {
            // Return while an input method composes (marked text) accepts its word, so the text view keeps that one.
            guard event.charactersIgnoringModifiers == "\r", !hasMarkedText() else { return super.keyDown(with: event) }
            if event.modifierFlags.contains(.shift) {
                insertNewlineIgnoringFieldEditor(nil)
            } else {
                onReturn()
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if focuses { window?.makeFirstResponder(self) }
        }

        /// The laid-out height at a width, in whole lines.
        func lines(width: CGFloat) -> Int {
            guard let layoutManager, let textContainer else { return 1 }
            textContainer.size = CGSize(width: width, height: .greatestFiniteMagnitude)
            layoutManager.ensureLayout(for: textContainer)
            return max(Int((layoutManager.usedRect(for: textContainer).height / LongTextField.lineHeight).rounded()), 1)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(_ text: Binding<String>) { self.text = text }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            text.wrappedValue = view.string
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    func makeNSView(context: Context) -> NSScrollView {
        // TextKit 1, whose layout manager gives the height at once.
        let view = TextView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        view.focuses = focuses
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.autoresizingMask = .width
        view.setAccessibilityLabel(label)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.documentView = view
        scroll.verticalScrollElasticity = .none
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? TextView else { return }
        context.coordinator.text = $text
        view.onReturn = onReturn
        view.insertionPointColor = NSColor(caret)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = Self.lineHeight
        paragraph.maximumLineHeight = Self.lineHeight
        // AppKit puts a taller line's extra space above the letters; the offset centres them, as the board does.
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(color), .paragraphStyle: paragraph, .baselineOffset: 1,
        ]
        view.typingAttributes = attributes
        if view.string != text { view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: attributes)) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let view = nsView.documentView as? TextView, let width = proposal.width, width > 0, width.isFinite else { return nil }
        return CGSize(width: width, height: CGFloat(min(view.lines(width: width), Self.maxLines)) * Self.lineHeight)
    }
}
