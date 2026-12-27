import AppKit
import SwiftUI
import Testing
@testable import VoiceCore
import VoiceLayerKit
import VoiceLink

/// VoicePill used as a person uses it: clicks and keys sent to the window an app places it in, its takes run by
/// Voice's own Attach over a scratch socket. The modes, sizes and button are boards V29 and V30, whose modes A, B
/// and D the author picked on Dec 24: the person can type while the microphone is off, in the waveform's small footprint.
@MainActor
@Suite(.serialized)
final class VoicePillTests {
    final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
    }

    let taker = AttachTests.FakeTaker()
    let listen = VoiceListen(app: "Kestrel")
    let attach: Attach
    let server: LinkServer
    let window = KeyWindow(contentRect: CGRect(x: 200, y: 200, width: 400, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
    var host: NSHostingView<VoicePill>!
    var sent: [String] = []
    var heard: [String] = []

    init() {
        _ = NSApplication.shared
        attach = Attach(taker: taker)
        attach.log = { _ in }
        server = LinkServer(path: "/tmp/vp-\(UUID().uuidString.prefix(8)).sock")
        window.isReleasedWhenClosed = false
    }

    isolated deinit {
        window.orderOut(nil)
        server.stop()
    }

    func place(_ input: VoiceInput) async throws {
        try server.start { [attach] conn in Task { @MainActor in attach.serve(conn) } }
        listen.onFinal = { [unowned self] text, _ in heard.append(text) }
        try listen.open(path: server.path)
        await until { self.listen.state == .ready }
        host = NSHostingView(rootView: VoicePill(listen, input: input) { [unowned self] in sent.append($0) })
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        await WindowClickTests.spin()
    }

    var size: CGSize { host.fittingSize }

    /// The button's centre: 20 across, 7 in from the pill's right edge and 6 up from its bottom.
    func clickButton(left: CGFloat = 0) async {
        window.setContentSize(size)
        await WindowClickTests.click(host, x: size.width - 17 - left, y: size.height - 16)
    }

    /// Puts the caret in the field by the window's focus, not a click: a text view holds a mouse-down in AppKit's own
    /// event loop until a real mouse-up, which never comes here.
    func focusField() async throws {
        func field(in view: NSView) -> NSTextView? {
            (view as? NSTextView) ?? view.subviews.lazy.compactMap { field(in: $0) }.first
        }
        #expect(window.makeFirstResponder(try #require(field(in: host))))
        await WindowClickTests.spin(0.1)
    }

    func type(_ text: String) async {
        for c in text { await key(String(c), code: 0) }
        await WindowClickTests.spin(0.1)
    }

    func pressReturn(shift: Bool = false) async {
        await key("\r", code: 36, flags: shift ? .shift : [])
        await WindowClickTests.spin(0.1)
    }

    func key(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = []) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            window.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                              context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                              isARepeat: false, keyCode: code)!)
        }
        await Task.yield()
    }

    /// The names an app's setting may hold; short text is not going forward.
    @Test func theSettingIsNoneTuckedOrLong() {
        #expect(VoiceInput.allCases.map(\.rawValue) == ["none", "tucked", "long"])
    }

    /// B: the small pill, its keyboard button, a one-line field, Return, then the mic back to voice and the keyboard
    /// button out of a take.
    @Test func tuckedOpensAFieldSendsAndReturnsToVoice() async throws {
        try await place(.tucked)
        #expect(size == CGSize(width: 80, height: 32))
        await clickButton()
        #expect(size == CGSize(width: 240, height: 32))
        #expect(attach.take == .idle)
        await type("Add oat milk to the list")
        await pressReturn()
        #expect(sent == ["Add oat milk to the list"])
        #expect(size.width == 240, "the field stays open for the next words")

        await clickButton()
        await until { self.listen.state == .recording }
        #expect(attach.take == .recording, "the empty field's button is the mic, which starts a take")
        await WindowClickTests.spin(0.1)
        #expect(size == CGSize(width: 80, height: 32))

        await clickButton()
        await until { !self.heard.isEmpty }
        #expect(heard == [taker.heard.text], "typing instead ends the take, whose words still arrive")
        #expect(size.width == 240)
        await type("ok")
        await pressReturn()
        #expect(sent.last == "ok", "the field that replaced the waveform takes the keys")
    }

    /// Once the field holds words the send arrow has the mic's place: the button sends them and starts no take.
    @Test func withWordsTypedTheButtonSends() async throws {
        try await place(.tucked)
        await clickButton()
        await type(" Rename this take ")
        await clickButton()
        #expect(sent == ["Rename this take"])
        await type("again")
        await pressReturn()
        #expect(sent.last == "again", "the field keeps the keys after a click on the arrow")
        #expect(taker.begins == 0)
    }

    /// D: always open, 280 wide, one line at rest, 18 more for each line to four, and scrolling after that. Return
    /// sends; Shift-Return breaks the line.
    @Test func longGrowsToFourLinesAndSendsThemAll() async throws {
        try await place(.long)
        #expect(size == CGSize(width: 280, height: 32))
        try await focusField()
        var heights: [CGFloat] = []
        for line in ["one", "two", "three", "four", "five"] {
            if line != "one" { await pressReturn(shift: true) }
            await type(line)
            heights.append(size.height)
        }
        #expect(heights == [32, 50, 68, 86, 86])
        await pressReturn()
        #expect(sent == ["one\ntwo\nthree\nfour\nfive"])
        #expect(size == CGSize(width: 280, height: 32))
    }

    /// D while listening: the same width on one line, with a level kept for each of the board's 58 bars.
    @Test func longKeepsItsSizeWhileListening() async throws {
        try await place(.long)
        await clickButton()
        await until { self.listen.state == .recording }
        #expect(attach.take == .recording)
        await WindowClickTests.spin(0.1)
        #expect(size == CGSize(width: 280, height: 32))
        #expect(listen.keep == 58)
        // Near the button's left edge, which a waveform too wide for the pill would push out from under the click.
        await clickButton(left: 9)
        await until { !self.heard.isEmpty }
        await type("ok")
        await pressReturn()
        #expect(sent == ["ok"], "typing instead puts the caret in the field")
    }

    /// A take the app starts with its own input, over words not yet sent, hands them back when it ends.
    @Test func wordsNotSentSurviveATake() async throws {
        try await place(.tucked)
        await clickButton()
        await type("Move the dentist")
        listen.start()
        await until { self.listen.state == .recording }
        await WindowClickTests.spin(0.1)
        #expect(size.width == 80)
        listen.stop()
        await until { self.listen.state == .ready }
        await WindowClickTests.spin(0.1)
        await type(" to Thursday")
        await clickButton()
        #expect(sent == ["Move the dentist to Thursday"])
    }

    /// A: nothing to tap and nowhere to type, wherever the click lands.
    @Test func voiceOnlyTakesNoClicksAndNoText() async throws {
        try await place(.none)
        #expect(size.height == 32)
        // The waveform's 34, the name, 8 between them, 10 and 14 at the ends and the border's 2: no room for a button.
        let name = ("Kestrel" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width
        #expect(abs(size.width - (34 + 8 + 10 + 14 + 2 + name)) < 1)
        window.setContentSize(size)
        for x in stride(from: 8, to: size.width, by: 16) { await WindowClickTests.click(host, x: x, y: 16) }
        await type("hello")
        await pressReturn()
        #expect(sent.isEmpty)
        #expect(taker.begins == 0)
    }
}
