import Foundation

extension AppModelStore {
    /// An attention row's `Processes` button: Pare's own tab, filtered to what the scan named.
    func showProcesses(_ pids: [Int32], select: (AppDestination) -> Void) {
        // The finding has no start times. Without a scan date nothing counts as seen.
        processes.show(pids: pids, seenAt: scan.lastScanStart ?? .distantPast)
        select(.processes)
    }
}
