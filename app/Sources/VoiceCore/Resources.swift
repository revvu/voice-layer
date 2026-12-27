import Foundation

/// Finds a bundled resource (models.json, system-prompt.txt, the turn models): in the app bundle's Resources, which
/// also serves voice-check inside the bundle, else, when run from app/, in the repo's experiments/ folder or the
/// models `make vendor` fetched.
public enum Resources {
    public static func url(_ name: String) -> URL? {
        let (base, ext) = ((name as NSString).deletingPathExtension, (name as NSString).pathExtension)
        if let u = Bundle.main.url(forResource: base, withExtension: ext) { return u }
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let candidates = [
            exe.deletingLastPathComponent().appendingPathComponent("../Resources/\(name)"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("../experiments/\(name)"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("vendor/models/\(name)"),
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }?.standardizedFileURL
    }

    public static func modelsFile() throws -> ModelsFile {
        guard let u = url("models.json") else { throw ModelError("models.json not found") }
        return try ModelsFile.load(u)
    }

    public static func systemPrompt() throws -> String {
        guard let u = url("system-prompt.txt") else { throw ModelError("system-prompt.txt not found") }
        return try String(contentsOf: u, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
