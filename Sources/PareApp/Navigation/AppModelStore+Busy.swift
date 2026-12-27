import Combine
import Foundation
import PareCore

/// Work that moves files or changes what is installed but has no task screen yet.
enum OutsideWork {
    static let restoring = "Restoring from History"
    /// Said when the task center is gone, which must count as busy.
    static let unknown = "another task"

    /// Homebrew is not here: its work without a task is `TaskCenter.homebrewWork`, for which every page waits.
    /// Nor is a clean, which is a task.
    static func label(
        isRestoring: Bool, maintenance: [String: MaintenanceViewModel.ActionState], ejecting: [OpenDiskImage] = [],
        isMovingCommands: Bool = false
    ) -> String? {
        (isRestoring ? restoring : nil)
            ?? PageActivity.maintenance(maintenance, ejecting: ejecting, isMovingCommands: isMovingCommands)?.label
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
        maintenance.leftBehind.busyCheck = taskIsRunning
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
        // An uninstall also waits for the work that has no task screen yet; the clean flows need no check of their own.
        apps.busyCheck = { [weak tasks, weak apps] in
            guard let tasks else { return OutsideWork.unknown }
            return tasks.busyLabel(excluding: apps) ?? tasks.outsideWork
        }
        return outsideWork.removeDuplicates().sink { [tasks] in tasks.setOutsideWork($0) }
    }

    /// A scan asked for outside Smart Scan; refused while a clean's Review or run needs the rows as they are.
    func runSmartScanFromOtherPage(start: (() -> Void)? = nil) {
        if let reason = cleanTask.scanRefusal ?? diskClean.scanRefusal {
            tasks.show(ShellNotice(id: UUID(), text: reason, isError: false))
            return
        }
        // A sub-page left open there would hide the scan; a task stays.
        tasks.closePage(in: .smartScan)
        if let start { start() } else { scan.runScan() }
    }

    /// Every value comes from the publisher: `@Published` sends in willSet.
    private var outsideWork: AnyPublisher<String?, Never> {
        let leftBehind = maintenance.leftBehind
        return history.$restoringRecordID.combineLatest(maintenance.$states, leftBehind.$ejecting, leftBehind.$removing)
            .map { restoring, maintenance, ejecting, removing in
                OutsideWork.label(
                    isRestoring: restoring != nil, maintenance: maintenance, ejecting: ejecting, isMovingCommands: !removing.isEmpty
                )
            }
            .eraseToAnyPublisher()
    }
}
