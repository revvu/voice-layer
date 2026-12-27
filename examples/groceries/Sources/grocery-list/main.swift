import Foundation
import GroceryList

// The tool Voice Layer's model runs: one short command per thing a person would ask, plain text a voice can read
// out, and a one-line reason with a failing status when something goes wrong.

let usage = "usage: grocery-list show | add ITEM... | remove ITEM..."

func fail(_ reason: String, status: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((reason + "\n").utf8))
    exit(status)
}

let list = GroceryList()
let command = CommandLine.arguments.dropFirst().first
let items = CommandLine.arguments.dropFirst(2)
    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    .filter { !$0.isEmpty }

do {
    switch command {
    case "show":
        let all = try list.items()
        print(all.isEmpty ? "The list is empty." : all.joined(separator: "\n"))
    case "add":
        guard !items.isEmpty else { fail("add: name at least one item", status: 2) }
        try list.add(items)
        print("Added \(items.joined(separator: ", ")).")
    case "remove":
        guard !items.isEmpty else { fail("remove: name at least one item", status: 2) }
        let all = try list.items()
        for item in items where !all.contains(where: { $0.caseInsensitiveCompare(item) == .orderedSame }) {
            fail("remove: \(item) is not on the list")
        }
        // Removing cannot be undone, so when Voice Layer runs it, it changes nothing yet: it prints what it would
        // remove and exits 10. Voice Layer asks the person, and runs it again with "yes" once they agree.
        if ProcessInfo.processInfo.environment["VOICE_LAYER_CONFIRM"] == "ask" {
            print("remove \(items.joined(separator: ", "))")
            exit(10)
        }
        try list.remove(items)
        print("Removed \(items.joined(separator: ", ")).")
    default:
        fail(usage, status: 2)
    }
} catch {
    fail("the list could not be read or saved: \(error.localizedDescription)")
}
