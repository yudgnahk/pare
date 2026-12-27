import Combine
import Foundation

extension AppModelStore {
    /// A folder that is measured sooner than this shows no mark.
    private static let measuringDelay: DispatchQueue.SchedulerTimeType.Stride = .milliseconds(400)

    /// Sidebar marks for work without a task screen. Every value comes from the publisher: `@Published` sends in willSet.
    func makePageActivityFeeds() -> [AnyCancellable] {
        let measuring = disk.$isLoading
            .removeDuplicates()
            .debounce(for: Self.measuringDelay, scheduler: DispatchQueue.main)
            .prepend(false)

        return [
            feed(.smartScan, scan.$state.map { $0 == .scanning ? .scanning : nil }),
            // A clean is a task and marks its row as one.
            feed(.disk, measuring.map { $0 ? .measuringFolders : nil }),
            feed(.maintenance, maintenance.$states.combineLatest(maintenance.leftBehind.$ejecting, maintenance.leftBehind.$removing)
                .map { PageActivity.maintenance($0, ejecting: $1, isMovingCommands: !$2.isEmpty) }),
            feed(.homebrew, homebrewActivity),
        ]
    }

    /// `isChanging` is read again on each value, so a task that ends while brew still runs leaves no gap.
    private var homebrewActivity: AnyPublisher<PageActivity?, Never> {
        let activity = homebrew.activity
        let hasTask = tasks.$running.map { $0.map { !$0.kind.movesFiles } ?? false }
        let changes = activity.changes.receive(on: DispatchQueue.main).prepend(())
        return hasTask.combineLatest(apps.$isRemovingRecord, homebrew.$isUpdatingList, changes)
            .map { hasTask, isRemoving, isUpdating, _ in
                .homebrew(
                    isRemovingRecord: isRemoving, isUpdatingList: isUpdating, isChanging: activity.isChanging, hasTask: hasTask
                )
            }
            .eraseToAnyPublisher()
    }

    /// Captures only `tasks`, which never points back at the store.
    private func feed<P: Publisher>(
        _ destination: AppDestination, _ activity: P
    ) -> AnyCancellable where P.Output == PageActivity?, P.Failure == Never {
        activity.removeDuplicates().sink { [tasks] in tasks.setActivity($0, for: destination) }
    }
}
