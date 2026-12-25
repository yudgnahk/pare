import Combine
import Foundation

extension AppModelStore {
    /// A folder that is measured sooner than this shows no mark.
    private static let measuringDelay: DispatchQueue.SchedulerTimeType.Stride = .milliseconds(400)

    /// Sidebar marks for work without a task screen. Every value comes from the publisher: `@Published` sends in willSet.
    func makePageActivityFeeds() -> [AnyCancellable] {
        // The page whose request was last on screen is the one that started the clean.
        let cleanOwner = cleanup.$pending
            .compactMap { $0 }
            .map { $0.isSmartScan ? AppDestination.smartScan : .disk }
            .prepend(.smartScan)
        let clean = cleanup.$state.map(PageActivity.cleanup).combineLatest(cleanOwner)
        let measuring = disk.$isLoading
            .removeDuplicates()
            .debounce(for: Self.measuringDelay, scheduler: DispatchQueue.main)
            .prepend(false)

        return [
            feed(.smartScan, scan.$state.combineLatest(clean).map { state, clean in
                state == .scanning ? .scanning : (clean.1 == .smartScan ? clean.0 : nil)
            }),
            feed(.disk, measuring.combineLatest(clean).map { isMeasuring, clean in
                (clean.1 == .disk ? clean.0 : nil) ?? (isMeasuring ? .measuringFolders : nil)
            }),
            feed(.maintenance, maintenance.$states.map { PageActivity.maintenance($0) }),
            feed(.homebrew, homebrew.$isUpdatingList.map { $0 ? .updatingHomebrewList : nil }),
        ]
    }

    /// Captures only `tasks`, which never points back at the store.
    private func feed<P: Publisher>(
        _ destination: AppDestination, _ activity: P
    ) -> AnyCancellable where P.Output == PageActivity?, P.Failure == Never {
        activity.removeDuplicates().sink { [tasks] in tasks.setActivity($0, for: destination) }
    }
}
