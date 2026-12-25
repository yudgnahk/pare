import Combine
import Foundation

/// Work that moves files or changes what is installed but has no task screen yet.
enum OutsideWork {
    static let restoring = "Restoring from History"
    /// Said when the task center is gone, which must count as busy.
    static let unknown = "another task"

    /// Homebrew is not here: each of its operations is a task, and counting one twice would make it wait for itself.
    static func label(
        clean: CleanupCoordinator.CleanupState, isRestoring: Bool, maintenance: [String: MaintenanceViewModel.ActionState]
    ) -> String? {
        PageActivity.cleanup(clean)?.label
            ?? (isRestoring ? restoring : nil)
            ?? PageActivity.maintenance(maintenance)?.label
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
        // A flow excuses itself; an upgrade is the update flow's task and is refused before this is asked.
        homebrew.busyCheck = { [weak tasks, weak homebrew] in
            guard let tasks else { return OutsideWork.unknown }
            return tasks.busyLabel(excluding: homebrew)
        }
        // Read only before a run starts on the task screen, which is never outside work itself.
        homebrew.outsideWorkCheck = { [weak tasks] in
            guard let tasks else { return OutsideWork.unknown }
            return tasks.outsideWork
        }
        homebrew.onRefusedRequest = { [weak tasks, weak homebrew] reason in
            // An upgrade asked for in Apps waits there.
            let destination = homebrew?.shownTask?.destination ?? .homebrew
            tasks?.show(ShellNotice(id: UUID(), text: reason, isError: false, action: ShellNoticeAction(title: "Show") {
                tasks?.reveal(destination)
                tasks?.dismissNotice()
            }))
        }
        apps.onRefusedRequest = { [weak tasks] reason in
            tasks?.show(ShellNotice(id: UUID(), text: reason, isError: false, action: ShellNoticeAction(title: "Show") {
                tasks?.reveal(.apps)
                tasks?.dismissNotice()
            }))
        }
        // An uninstall also waits for the work that has no task screen yet; the clean flow needs no check of its own.
        apps.busyCheck = { [weak tasks, weak apps] in
            guard let tasks else { return OutsideWork.unknown }
            return tasks.busyLabel(excluding: apps) ?? tasks.outsideWork
        }
        return outsideWork.removeDuplicates().sink { [tasks] in tasks.setOutsideWork($0) }
    }

    /// A scan asked for outside Smart Scan; refused while the clean's Review or run needs the rows as they are.
    func runSmartScanFromOtherPage() {
        guard let reason = cleanTask.scanRefusal else { return scan.runScan() }
        tasks.show(ShellNotice(id: UUID(), text: reason, isError: false))
    }

    /// Every value comes from the publisher: `@Published` sends in willSet.
    private var outsideWork: AnyPublisher<String?, Never> {
        cleanup.$state
            .combineLatest(cleanup.$owner, history.$restoringRecordID, maintenance.$states)
            .map { state, owner, restoring, maintenance in
                // The Smart Scan clean is a task; counted here too, it would wait for itself.
                OutsideWork.label(
                    clean: owner == .diskReview ? state : .idle, isRestoring: restoring != nil, maintenance: maintenance
                )
            }
            .eraseToAnyPublisher()
    }
}
