import Foundation
import Testing
@testable import VoiceCore
import VoiceUI

/// The hands-free window's two wake signs (V21 to V23): the label names the wake mode that is on, and a level 2
/// segment with words that the wake mode drops shows "Last turn didn't wake Voice" until the next segment's speech
/// starts, the level changes or Voice pauses. Conversation.lastTurnDropped is the one value behind the line.
@MainActor
@Suite struct WakeSignsTests {
    typealias Rig = WakeNameTests.Rig

    /// A segment that the name setting drops, waited for until listening goes on.
    func dropped(_ r: Rig, _ text: String = "So I was telling Sam about the zeppelin trip.") async {
        await r.segment(text)
        await until { r.wakeLines.contains { $0.hasPrefix("Voice: wake dropped ") } }
        await until { r.conversation.phase == .waiting }
    }

    @Test func aDroppedSegmentWithWordsSetsTheLineAndTheNextSpeechClearsIt() async {
        let r = await Rig()
        #expect(!r.conversation.lastTurnDropped)
        await dropped(r)
        #expect(r.conversation.lastTurnDropped)
        // It stays while Voice waits for speech.
        try? await Task.sleep(for: .milliseconds(100))
        #expect(r.conversation.lastTurnDropped)
        // The next segment's speech starts: the line goes, before its words are known.
        r.watcher.transcript = "Kestrel, show the list."
        r.watcher.hear(.started)
        await until { r.conversation.phase == .hearing }
        #expect(!r.conversation.lastTurnDropped)
        r.model("com.example.kestrel").passes = [[.text("Done.")]]
        r.watcher.hear(.ended)
        await until { r.records.count == 1 }
        await r.conversation.waitUntilWaiting()
        #expect(!r.conversation.lastTurnDropped)
    }

    @Test func aSecondDropShowsTheLineAgain() async {
        let r = await Rig()
        await dropped(r)
        await dropped(r, "And then the ferry left without us.")
        #expect(r.conversation.lastTurnDropped)
    }

    @Test func aLevelChangeClearsIt() async {
        let r = await Rig()
        await dropped(r)
        r.conversation.setLevel(.interrupt)
        #expect(r.conversation.level == .interrupt)
        #expect(!r.conversation.lastTurnDropped)
    }

    @Test func goingBackToLevelOneClearsIt() async {
        let r = await Rig()
        await dropped(r)
        r.conversation.setLevel(.clickToTalk)
        #expect(!r.conversation.lastTurnDropped)
    }

    @Test func pausingClearsIt() async {
        let r = await Rig()
        await dropped(r)
        await r.conversation.press()  // the pause control
        #expect(r.conversation.paused)
        #expect(!r.conversation.lastTurnDropped)
    }

    @Test func anEmptySegmentSetsNothing() async {
        let r = await Rig()
        await dropped(r, "")
        #expect(r.wakeLines.first?.hasSuffix("(no words)") == true)
        #expect(!r.conversation.lastTurnDropped)
    }

    @Test func aSegmentNamingAnOpenAppSetsNothing() async {
        let r = await Rig()
        r.model("com.example.kestrel").passes = [[.text("Added.")]]
        await r.segment("Kestrel, add milk and eggs.")
        await until { r.records.count == 1 }
        await r.conversation.waitUntilWaiting()
        #expect(!r.conversation.lastTurnDropped)
    }

    @Test func aNamedAppThatIsNotOpenStaysSpokenOnly() async {
        let r = await Rig()
        await r.segment("Heron, what's the date?")
        await until { r.records.count == 1 }
        await r.conversation.waitUntilWaiting()
        #expect(r.speaker.said == ["Heron isn't open."])
        #expect(!r.conversation.lastTurnDropped)
    }

    @Test func withTheModeOffNothingIsEverSet() async {
        let r = await Rig(mode: nil)
        r.model(nil).passes = [[.text("Sure.")]]
        await r.segment("So I was telling Sam about the zeppelin trip.")
        await until { r.records.count == 1 }
        await r.conversation.waitUntilWaiting()
        #expect(!r.conversation.lastTurnDropped)
    }

    @Test func theHandsFreeLabelNamesTheWakeMode() {
        #expect(WakeSigns.label(paused: false, wake: .name) == "Hands-free · wakes on a name")
        #expect(WakeSigns.label(paused: false, wake: .jev) == "Hands-free · wakes when spoken to")
        #expect(WakeSigns.label(paused: false, wake: nil) == "Hands-free")
        #expect(WakeSigns.label(paused: true, wake: .name) == "Paused")
        #expect(WakeSigns.label(paused: true, wake: nil) == "Paused")
        #expect(WakeSigns.dropped == "Last turn didn't wake Voice")
        // The controls carry the mode to the label; without one they are plain Hands-free, as before.
        #expect(WindowControls.handsFree(paused: false, wake: .name).label == "Hands-free · wakes on a name")
        #expect(WindowControls.handsFree(paused: false, wake: .jev).label == "Hands-free · wakes when spoken to")
        #expect(WindowControls.handsFree(paused: false).label == "Hands-free")
        #expect(WindowControls.handsFree(paused: true, wake: .name).label == "Paused")
        #expect(WindowControls.talk.label == nil)
    }
}
