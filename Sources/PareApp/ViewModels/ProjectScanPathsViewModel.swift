import Foundation
import PareCore

@MainActor
final class ProjectScanPathsViewModel: ObservableObject {
    @Published private(set) var paths: [String] = []

    private let store: ProjectScanPathStore

    init(store: ProjectScanPathStore) {
        self.store = store
        paths = store.paths
    }

    func addFolder() {
        guard let url = FolderPicker.pick(message: "Choose a project folder", prompt: "Add") else { return }
        add(url.path)
    }

    func add(_ path: String) {
        store.add(path)
        paths = store.paths
    }

    func removePath(_ path: String) {
        store.remove(path)
        paths = store.paths
    }
}
