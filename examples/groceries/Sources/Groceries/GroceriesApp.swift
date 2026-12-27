import GroceryList
import SwiftUI
import VoiceLayerKit

@main
struct GroceriesApp: App {
    var body: some Scene {
        Window("Groceries", id: "groceries") { ContentView() }
            .windowResizability(.contentSize)
    }
}

/// The list on screen. It reads the file again whenever the file changes, so what the tool does shows at once.
@MainActor @Observable
final class Groceries {
    private(set) var items: [String] = []
    private(set) var problem: String?
    private let list = GroceryList()
    @ObservationIgnored private var watch: DispatchSourceFileSystemObject?

    init() {
        // The folder is watched, not the file: every save replaces the file, and a watch on the old one goes quiet.
        let folder = list.file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let descriptor = open(folder.path, O_EVTONLY)
        if descriptor >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.reload() } }
            source.setCancelHandler { close(descriptor) }
            source.activate()
            watch = source
        }
        reload()
    }

    /// Adds what was typed or said, with no model in between: "Milk, eggs, and bread." is three items.
    func add(_ words: String) {
        let names = words.split(separator: ",").map { part in
            var name = part.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".?!")))
            if name.lowercased().hasPrefix("and ") { name = String(name.dropFirst(4)) }
            return name
        }.filter { !$0.isEmpty }
        if !names.isEmpty { attempt { try list.add(names) } }
    }

    func remove(_ item: String) { attempt { try list.remove([item]) } }

    private func reload() { attempt {} }

    private func attempt(_ change: () throws -> Void) {
        do {
            try change()
            items = try list.items()
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}

struct ContentView: View {
    @State private var groceries = Groceries()
    @State private var ear = VoiceListen(app: "Groceries")
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if groceries.items.isEmpty {
                Text("Nothing to buy")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(groceries.items.enumerated()), id: \.offset) { _, item in
                            HStack {
                                Text(item)
                                Spacer()
                                Button("Remove \(item)", systemImage: "xmark") { groceries.remove(item) }
                                    .labelStyle(.iconOnly)
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if let line = groceries.problem ?? ear.error ?? (ear.state == .closed ? "Open Voice to talk. Typing works without it." : nil) {
                Text(line).font(.callout).foregroundStyle(.secondary)
            }
            // Typed words come to the closure, spoken ones to the listen's onFinal.
            VoicePill(ear, input: .long) { groceries.add($0) }
                .frame(maxWidth: .infinity)
        }
        .padding(20)
        .frame(width: 340, height: 380)
        .onAppear { ear.onFinal = { words, _ in groceries.add(words) } }
        // Voice may start after this app, so it tries again each time the window comes forward.
        .onChange(of: phase, initial: true) { if phase == .active, ear.state == .closed { try? ear.open() } }
    }
}
