import Foundation
import PareCore

/// What each page says in the sidebar while it works without a task screen.
extension PageActivity {
    static let scanning = PageActivity(label: "Scanning")
    static let updatingHomebrewList = PageActivity(label: "Updating the Homebrew list")
    static let measuringFolders = PageActivity(label: "Measuring folders")

    static func maintenance(
        _ states: [String: MaintenanceViewModel.ActionState], actions: [MaintenanceAction] = MaintenanceCatalog.all
    ) -> PageActivity? {
        let running = states.filter { $0.value.isRunning }
        guard let first = running.keys.sorted().first else { return nil }
        guard running.count == 1 else { return PageActivity(label: "Running \(running.count) maintenance actions") }
        let title = actions.first { $0.id == first }?.title
        return PageActivity(label: title.map { "Running: \($0)" } ?? "Running a maintenance action")
    }

    /// A clean leaves its sheet when it starts, so the user can be on another page while it runs.
    static func cleanup(_ state: CleanupCoordinator.CleanupState) -> PageActivity? {
        switch state {
        case .cleaning: return PageActivity(label: "Cleaning")
        case .undoing: return PageActivity(label: "Undoing the last clean")
        case .idle, .confirming, .done, .undone, .error: return nil
        }
    }
}
