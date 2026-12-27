import Foundation

/// The most seconds a test waits for something that should happen, before it fails instead of hanging the suite. It
/// is no statement about how fast Voice is: with several suites running on one Mac, a wait that takes milliseconds
/// alone has taken 6 s, so a tighter limit fails on the Mac's load and not on Voice.
public let hangGuard = 30.0

/// Settings of a test's own, in a file of their own that goes when they do. A suite name shared by every run lets two
/// runs on one Mac (two working copies) write over each other's settings mid-test. The name is a path in a temporary
/// folder, since a plain name leaves its file in ~/Library/Preferences for good.
public final class ScratchDefaults: UserDefaults {
    private var folder: URL?

    public convenience init() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("voice-defaults-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.init(suiteName: folder.appendingPathComponent("settings").path)!
        self.folder = folder
    }

    deinit { if let folder { try? FileManager.default.removeItem(at: folder) } }
}
