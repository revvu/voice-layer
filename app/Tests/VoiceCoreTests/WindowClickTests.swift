import AppKit
import SwiftUI
import Testing
@testable import VoiceCore
@testable import VoiceUI

/// Clicks on Voice's window, delivered inside the process: the panel the app builds (MainPanel), holding the window's
/// views as ContentView composes them, gets a mouse-down and mouse-up through NSWindow.sendEvent at a control's place.
///
/// What it is for: the app's own handling of a click (the panel's flags, the first click on a window that is not key,
/// hit testing, the picker's popover), on a Mac where no process may post real clicks (a locked screen, no
/// Accessibility). It skips the window server, so it cannot see another window in front of the panel, and the app
/// never becomes the app in front, as Voice never does.
/// Why no library covers it: XCUITest needs Xcode; ViewInspector calls SwiftUI's closures directly and skips hit
/// testing, which is where the click was lost; cliclick, Hammerspoon and AXPress need the Accessibility or
/// event-posting permission. These tests freeze it; `aClickOnTalkPresses` is its positive control.
@MainActor
@Suite(.serialized)
struct WindowClickTests {
    /// What the clicks reached.
    @Observable final class Reached {
        var presses = 0
        var pickerOpen = false
        var levels: [Level] = []
        var models: [String] = []
        var stts: [String] = []
    }

    /// The window's content as ContentView composes it, on stand-in data: the actions record instead of starting the
    /// microphone.
    struct Content: View {
        @Bindable var reached: Reached
        let data: PickerData

        var body: some View {
            VoiceWindow(state: .idle, level: 0, modelName: "Apple Intelligence", controls: .talk,
                        pickerOpen: $reached.pickerOpen, onPress: { reached.presses += 1 }) {
                ScrollView {
                    PickerView(data: data,
                               actions: PickerActions(chooseModel: { [reached] in reached.models.append($0) },
                                                      chooseSTT: { [reached] in reached.stts.append($0) },
                                                      chooseVoice: { _ in }, saveKey: { _, _ in },
                                                      chooseLevel: { [reached] in reached.levels.append($0) }))
                }
                .frame(width: 420)
                .frame(maxHeight: 720)
            }
        }
    }

    static func picker(models: [ModelsFile.Model] = [], stt: [PickerData.Option] = []) -> PickerData {
        PickerData(models: models, states: [:], chosenModel: "", stt: stt, chosenSTT: "", voices: [], chosenVoice: "",
                   keySaved: false)
    }

    /// Lets AppKit and SwiftUI run what they queued (layout, the popover's presentation), yielding the main actor so
    /// other suites' main-actor work runs on time.
    static func spin(_ seconds: Double = 0.3) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    /// A click at a point of a hosting view, in SwiftUI's coordinates (top-left origin, below the safe area: the
    /// panel's titlebar, the popover's arrow and border), sent to its window.
    static func click(_ host: NSView, x: CGFloat, y: CGFloat) async {
        let window = host.window!
        let inWindow = host.convert(CGPoint(x: host.safeAreaInsets.left + x, y: host.safeAreaInsets.top + y), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                           clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
            window.sendEvent(event)
            await spin(0.05)
        }
        await spin()
    }

    static func hostingView(in view: NSView) -> NSView? {
        if view.className.contains("HostingView") { return view }
        for sub in view.subviews { if let found = hostingView(in: sub) { return found } }
        return nil
    }

    /// Opens the panel, clicks the model name and returns the popover's hosting view. The model control is 30 high
    /// at 16 from the top of the window's content (V1).
    func openPicker(_ data: PickerData) async throws -> (NSPanel, Reached, NSView) {
        _ = NSApplication.shared
        let reached = Reached()
        let panel = MainPanel.make(Content(reached: reached, data: data))
        panel.setFrameOrigin(NSPoint(x: 200, y: 200))
        panel.orderFrontRegardless()
        await Self.spin()
        await Self.click(panel.contentView!, x: 210, y: 16 + 15)
        #expect(reached.pickerOpen, "the model name opens the picker")
        let popover = try #require(NSApp.windows.first { $0 !== panel && $0.isVisible && $0.className.contains("Popover") },
                                   "the picker's popover is on screen")
        let picker = try #require(Self.hostingView(in: popover.contentView!), "the popover hosts the picker")
        return (panel, reached, picker)
    }

    /// Closes the picker and the panel, so no popover is left for the next test to find.
    func close(_ panel: NSPanel, _ reached: Reached) async {
        reached.pickerOpen = false
        await Self.spin()
        panel.orderOut(nil)
    }

    /// The positive control: a click on Talk reaches onPress, so the harness delivers clicks at all.
    @Test func aClickOnTalkPresses() async {
        _ = NSApplication.shared
        let reached = Reached()
        let panel = MainPanel.make(Content(reached: reached, data: Self.picker()))
        defer { panel.orderOut(nil) }
        panel.orderFrontRegardless()
        await Self.spin()
        let host = panel.contentView!
        // The Talk button's centre: the middle of the 96-high controls block, 40 above the content's bottom.
        await Self.click(host, x: 210, y: host.bounds.height - host.safeAreaInsets.top - 40 - 48)
        #expect(reached.presses == 1)
        #expect(!NSApp.isActive, "the clicks reach a panel of an app that is not in front, as Voice is")
    }

    /// The model name opens the picker; "Hands-free" in its Level row picks level 2. The Level row (V6) sits under
    /// the picker's 20 of padding, its 16-high heading and 8 of gap; inside the row's 2 of padding its three cells are
    /// 52 high, and "Hands-free" is the middle one.
    @Test func handsFreeInTheLevelRowPicksLevel2() async throws {
        let (panel, reached, picker) = try await openPicker(Self.picker())
        await Self.click(picker, x: 210, y: 20 + 16 + 8 + 2 + 26)
        #expect(reached.levels == [.handsFree])
        await close(panel, reached)
    }

    /// A model row takes the click: the Model section starts 24 under the Level row (at 124), its heading is 16 high
    /// with 4 under it, and a row's name line starts 10 inside it; the radio is the row's first 16.
    @Test func aModelRowPicksItsModel() async throws {
        let models = try MenuBarTests.models()
        let (panel, reached, picker) = try await openPicker(Self.picker(models: [models[1]]))
        await Self.click(picker, x: 20 + 8, y: 124 + 16 + 4 + 10 + 9)
        #expect(reached.models == [models[1].id])
        await close(panel, reached)
    }

    /// A Speech to text row takes the click: with no model rows, that section starts 24 under the Model heading (at
    /// 168); its first row sits under a 16-high heading and 8 of gap.
    @Test func aSpeechToTextRowPicksIt() async throws {
        let (panel, reached, picker) = try await openPicker(Self.picker(stt: [.init(id: "parakeet", label: "Parakeet v2")]))
        await Self.click(picker, x: 20 + 8, y: 168 + 16 + 8 + 9)
        #expect(reached.stts == ["parakeet"])
        await close(panel, reached)
    }
}
