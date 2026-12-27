import Foundation

/// A grocery list in a text file, one item per line.
public struct GroceryList: Sendable {
    public let file: URL

    /// `GROCERIES_FILE` moves the list, so that trying the tool in a terminal need not touch the real one.
    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        if let path = environment["GROCERIES_FILE"], !path.isEmpty {
            file = URL(fileURLWithPath: path)
        } else {
            file = URL.applicationSupportDirectory.appending(path: "Groceries/list.txt")
        }
    }

    public func items() throws -> [String] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
    }

    public func add(_ new: [String]) throws {
        try change { $0 + new.map { $0.replacing("\n", with: " ") } }
    }

    /// Removes one line per name, compared without regard to case: "milk" removes "Milk".
    public func remove(_ names: [String]) throws {
        try change { items in
            var items = items
            for name in names {
                if let i = items.firstIndex(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { items.remove(at: i) }
            }
            return items
        }
    }

    /// The window and the tool can write at the same moment, so each takes a lock around reading and writing back.
    private func change(_ edit: ([String]) -> [String]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let lock = open(file.path + ".lock", O_CREAT | O_RDWR | O_EXLOCK, 0o600)
        guard lock >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(lock) }
        try edit(items()).map { $0 + "\n" }.joined().write(to: file, atomically: true, encoding: .utf8)
    }
}
