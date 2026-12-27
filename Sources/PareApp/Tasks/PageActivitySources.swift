import Foundation
import PareCore

/// What each page says in the sidebar while it works without a task screen.
extension PageActivity {
    static let scanning = PageActivity(label: "Scanning")
    static let updatingHomebrewList = PageActivity(label: "Updating the Homebrew list")
    static let removingHomebrewRecord = PageActivity(label: "Removing Homebrew's record")
    /// Its task ended, but brew did not end in time after Stop, a failure or the time limit.
    static let stoppingHomebrew = PageActivity(label: "Stopping Homebrew")
    static let measuringFolders = PageActivity(label: "Measuring folders")
    static let movingCommands = PageActivity(label: "Moving commands to the Trash")

    /// Homebrew at work that no task in Progress stands for; a task's own run never counts, or it would wait for itself.
    static func homebrew(isRemovingRecord: Bool, isUpdatingList: Bool, isChanging: Bool, hasTask: Bool) -> PageActivity? {
        if isRemovingRecord { return .removingHomebrewRecord }
        if isUpdatingList { return .updatingHomebrewList }
        return isChanging && !hasTask ? .stoppingHomebrew : nil
    }

    static func maintenance(
        _ states: [String: MaintenanceViewModel.ActionState], ejecting: [OpenDiskImage] = [],
        isMovingCommands: Bool = false, actions: [MaintenanceAction] = MaintenanceCatalog.all
    ) -> PageActivity? {
        let running = states.filter { $0.value.isRunning }
        let count = running.count + ejecting.count + (isMovingCommands ? 1 : 0)
        guard count < 2 else { return PageActivity(label: "Running \(count) maintenance actions") }
        if let image = ejecting.first { return PageActivity(label: "Ejecting \(image.name)") }
        if isMovingCommands { return .movingCommands }
        guard let first = running.keys.first else { return nil }
        let title = actions.first { $0.id == first }?.title
        return PageActivity(label: title.map { "Running: \($0)" } ?? "Running a maintenance action")
    }

    /// What a clean's task says while it runs.
    static func cleanup(_ state: CleanupCoordinator.CleanupState) -> PageActivity? {
        switch state {
        case .cleaning: return PageActivity(label: "Cleaning")
        case .undoing: return PageActivity(label: "Undoing the last clean")
        case .idle, .done, .undone, .error: return nil
        }
    }
}
