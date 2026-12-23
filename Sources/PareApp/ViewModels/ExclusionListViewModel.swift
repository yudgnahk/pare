import Foundation
import PareCore

@MainActor
final class ExclusionListViewModel: ObservableObject {
    @Published private(set) var entries: [ExclusionEntry] = []
    /// Non-nil when a store operation failed (R0.9 — no silent failures).
    @Published var errorMessage: String?

    private let store: ExclusionStore
    /// Gets the saved paths, so results on screen can drop what they cover.
    private let onAdded: @MainActor ([String]) -> Void

    init(store: ExclusionStore = .shared, onAdded: @escaping @MainActor ([String]) -> Void = { _ in }) {
        self.store = store
        self.onAdded = onAdded
        load()
    }

    func load() {
        do {
            entries = try store.load().entries
            errorMessage = nil
        } catch {
            // Rows already shown stay: the list on disk may still be in force.
            errorMessage = "Could not load exclusions: \(error.localizedDescription)"
        }
    }

    func addFolder() {
        guard let folder = FolderPicker.pick(message: "Choose a folder to exclude", prompt: "Exclude") else { return }
        add(folder: folder)
    }

    func add(folder: URL) {
        let paths = Self.spellings(of: folder)
        do {
            try store.addEntries(paths.map { ExclusionEntry(path: $0) })
        } catch {
            errorMessage = "Not saved: \(error.localizedDescription)"
            return
        }
        load()
        onAdded(paths)
    }

    /// A linked folder is excluded by its real path too, because scans may report either.
    private static func spellings(of folder: URL) -> [String] {
        let chosen = folder.standardizedFileURL.path
        let real = ScanPolicy.canonicalPathURL(folder.resolvingSymlinksInPath()).path
        return chosen == real ? [chosen] : [chosen, real]
    }

    func remove(id: UUID) {
        do {
            try store.removeEntry(id: id)
            entries.removeAll { $0.id == id }
            errorMessage = nil
        } catch {
            // Keep the entry visible — the persisted store still contains it.
            errorMessage = "Could not remove exclusion: \(error.localizedDescription)"
        }
    }
}
