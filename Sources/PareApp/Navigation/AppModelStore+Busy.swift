import Combine
import Foundation

/// Work that moves files or changes what is installed but has no task screen yet.
enum OutsideWork {
    static let restoring = "Restoring from History"
    static let brewCleanup = "Homebrew cleanup"
    /// Said when the task center is gone, which must count as busy.
    static let unknown = "another task"

    static func label(
        clean: CleanupCoordinator.CleanupState, isRestoring: Bool, maintenance: [String: MaintenanceViewModel.ActionState],
        brew: HomebrewManagerViewModel.OperationState, isBrewCleaningUp: Bool, brewRunIsTask: Bool = false
    ) -> String? {
        PageActivity.cleanup(clean)?.label
            ?? (isRestoring ? restoring : nil)
            ?? PageActivity.maintenance(maintenance)?.label
            // A run with a task screen is a task: counting it here too would make it wait for itself.
            ?? (brewRunIsTask ? nil : brewLabel(brew))
            ?? (isBrewCleaningUp ? brewCleanup : nil)
    }

    /// "Uninstall Casks…" reads "Uninstall Casks" inside a sentence.
    private static func brewLabel(_ state: HomebrewManagerViewModel.OperationState) -> String? {
        guard case .running(let label) = state else { return nil }
        return label.hasSuffix("…") ? String(label.dropLast()) : label
    }
}

extension AppModelStore {
    /// The one place that answers "may this start now" for every view model.
    func connectBusyChecks() -> AnyCancellable {
        let taskIsRunning: BusyCheck = { [weak tasks] in
            guard let tasks else { return OutsideWork.unknown }
            return tasks.busyLabel(excluding: nil)
        }
        cleanup.busyCheck = taskIsRunning
        history.busyCheck = taskIsRunning
        maintenance.busyCheck = taskIsRunning
        processes.busyCheck = taskIsRunning
        // A flow excuses itself; an upgrade still shows in the old sheet and counts as outside work.
        homebrew.busyCheck = { [weak tasks, weak homebrew] in
            guard let tasks else { return OutsideWork.unknown }
            return tasks.busyLabel(excluding: homebrew)
        }
        // Read only before a run starts on the task screen, which is never outside work itself.
        homebrew.outsideWorkCheck = { [weak tasks] in
            guard let tasks else { return OutsideWork.unknown }
            return tasks.outsideWork
        }
        homebrew.onRefusedRequest = { [weak tasks] reason in
            tasks?.show(ShellNotice(id: UUID(), text: reason, isError: false, action: ShellNoticeAction(title: "Show") {
                tasks?.reveal(.homebrew)
                tasks?.dismissNotice()
            }))
        }
        // An uninstall also waits for the work that has no task screen yet.
        apps.busyCheck = { [weak tasks, weak apps] in
            guard let tasks else { return OutsideWork.unknown }
            return tasks.busyLabel(excluding: apps) ?? tasks.outsideWork
        }
        return outsideWork.removeDuplicates().sink { [tasks] in tasks.setOutsideWork($0) }
    }

    /// Every value comes from the publisher: `@Published` sends in willSet.
    private var outsideWork: AnyPublisher<String?, Never> {
        let brew = homebrew.$operationState.combineLatest(homebrew.$isCleaningUp, homebrew.$taskRun, homebrew.$leaving)
        return cleanup.$state
            .combineLatest(history.$restoringRecordID, maintenance.$states, brew)
            .map { clean, restoring, maintenance, brew in
                OutsideWork.label(
                    clean: clean, isRestoring: restoring != nil, maintenance: maintenance,
                    brew: brew.0, isBrewCleaningUp: brew.1, brewRunIsTask: brew.2 != nil || brew.3 != nil
                )
            }
            .eraseToAnyPublisher()
    }
}
