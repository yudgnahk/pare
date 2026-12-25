import Darwin
import Foundation

/// Absolute paths of executables running right now; nil when the snapshot is unavailable.
public protocol RunningExecutablesProviding: Sendable {
    func runningExecutablePaths() async -> [String]?
}

/// Every process's executable from `proc_pidpath`: the kernel's path of the running image, so processes `ps`
/// shows without a path are covered and a launcher symlink later repointed cannot hide the old version.
public struct LibprocRunningExecutablesProvider: RunningExecutablesProviding {
    private let listPIDs: @Sendable () -> [pid_t]?
    private let pathForPID: @Sendable (pid_t) -> String?

    public init() {
        self.init(listPIDs: { try? ProcessPolicy.allPIDs() }, pathForPID: { ProcessPolicy.executablePath(pid: $0) })
    }

    /// Tests inject a failing pid listing or canned paths.
    init(listPIDs: @escaping @Sendable () -> [pid_t]?, pathForPID: @escaping @Sendable (pid_t) -> String?) {
        self.listPIDs = listPIDs
        self.pathForPID = pathForPID
    }

    public func runningExecutablePaths() async -> [String]? {
        guard let pids = listPIDs() else { return nil }
        let paths = Set(pids.compactMap(pathForPID).filter { $0.hasPrefix("/") })
        // No path at all is not a real process list; treat it as unavailable.
        return paths.isEmpty ? nil : paths.sorted()
    }
}
