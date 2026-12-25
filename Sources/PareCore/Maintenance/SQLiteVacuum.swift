import Foundation

/// One database Pare may compact, and the app that must be quit first.
public struct SQLiteVacuumTarget: Sendable, Equatable {
    public let label: String
    public let path: String
    public let ownerBundleIdentifier: String?
    public let ownerName: String?

    public init(label: String, path: String, ownerBundleIdentifier: String?, ownerName: String?) {
        self.label = label
        self.path = path
        self.ownerBundleIdentifier = ownerBundleIdentifier
        self.ownerName = ownerName
    }
}

/// What happened to one database, or to one Pare could not look for.
public struct SQLiteVacuumResult: Sendable, Equatable {
    public enum Status: Sendable, Equatable {
        case compacted
        /// Rewritten, but a reader kept the WAL open, so the space is not back yet.
        case walStillOpen
        case ownerRunning
        case noAccess
        case notEnoughSpace
        case spaceUnknown
        case damaged
        case inUse
        case failed

        /// Follows "Skipped Mail: "; nil when the database was compacted.
        var skipReason: String? {
            switch self {
            case .compacted, .walStillOpen: return nil
            case .ownerRunning: return "still open"
            case .noAccess: return "no Full Disk Access"
            case .notEnoughSpace: return "not enough free space"
            case .spaceUnknown: return "free space unknown"
            case .damaged: return "database damaged"
            case .inUse: return "database in use"
            case .failed: return "database error"
            }
        }
    }

    public let name: String
    public let status: Status

    public init(name: String, status: Status) {
        self.name = name
        self.status = status
    }

    /// Done only when every database was compacted; otherwise one sentence per reason, in list order.
    public static func outcome(of results: [SQLiteVacuumResult]) -> MaintenanceOutcome {
        guard !results.isEmpty else { return .nothingDone("No databases found.") }
        var statuses: [Status] = []
        for result in results where result.status != .compacted && !statuses.contains(result.status) {
            statuses.append(result.status)
        }
        guard !statuses.isEmpty else { return .done }
        let sentences = statuses.map { status -> String in
            var names: [String] = []
            for result in results where result.status == status && !names.contains(result.name) { names.append(result.name) }
            let joined = names.joined(separator: " and ")
            return status.skipReason.map { "Skipped \(joined): \($0)." } ?? "\(joined): space comes back once its database closes."
        }
        let reason = sentences.joined(separator: " ")
        return results.contains { $0.status.skipReason == nil } ? .partlyDone(reason) : .nothingDone(reason)
    }
}

/// The `sqlite3` invocations for one database. In WAL mode VACUUM rewrites the whole file through
/// the `-wal` side file, so a TRUNCATE checkpoint on each side keeps it from staying database-sized.
public enum SQLiteVacuumPlan {
    static let quickCheck = "PRAGMA quick_check;"
    static let truncateCheckpoint = "PRAGMA wal_checkpoint(TRUNCATE);"
    static let vacuum = "VACUUM;"

    /// Argument lists for `sqlite3`; the first is the integrity check whose output must be `ok`.
    /// `-init /dev/null` stops a user's `~/.sqliterc` (e.g. `.headers on`) from changing the output parsed here.
    public static func steps(dbPath: String) -> [[String]] {
        [quickCheck, truncateCheckpoint, vacuum, truncateCheckpoint].map { [dbPath, "-init", "/dev/null", $0] }
    }

    /// `wal_checkpoint` prints `busy|log|checkpointed` and exits 0 even when a reader blocked it.
    static func checkpointWasBlocked(_ output: String) -> Bool {
        output.split(separator: "|").first?.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
    }
}

/// Runs `SQLiteVacuumPlan` per database, skipping any that is corrupt, busy, owned by a running app,
/// or larger than half the free space. One failing database never stops the others.
public struct SQLiteVacuumRunner: Sendable {
    public static let defaultSQLite3Path = "/usr/bin/sqlite3"

    /// VACUUM needs room for a full copy of the database plus its WAL.
    static let requiredFreeSpaceMultiplier: Int64 = 2

    private let processRunner: any ProcessRunning
    private let freeSpace: any VolumeFreeSpaceProviding
    private let runningApps: any RunningAppsProviding
    private let sqlite3Path: String

    public init(
        processRunner: any ProcessRunning,
        freeSpace: any VolumeFreeSpaceProviding = SystemVolumeFreeSpace(),
        runningApps: any RunningAppsProviding = WorkspaceRunningAppsProvider(),
        sqlite3Path: String = SQLiteVacuumRunner.defaultSQLite3Path
    ) {
        self.processRunner = processRunner
        self.freeSpace = freeSpace
        self.runningApps = runningApps
        self.sqlite3Path = sqlite3Path
    }

    public func vacuum(_ targets: [SQLiteVacuumTarget], log: @Sendable (String) -> Void) async -> [SQLiteVacuumResult] {
        let volume = targets.first.map { URL(fileURLWithPath: $0.path).deletingLastPathComponent() }
        if let volume {
            log("Free space before: \(Self.formatted(freeSpace.bytesAvailableNow(forVolumeContaining: volume)))")
        }
        var results: [SQLiteVacuumResult] = []
        for target in targets {
            log("→ Vacuuming \(target.label)…")
            let status: SQLiteVacuumResult.Status
            if let skip = skipReason(for: target) {
                log("  ⚠ Skipped \(target.label): \(skip.detail)")
                status = skip.status
            } else {
                status = await run(target, log: log)
            }
            results.append(SQLiteVacuumResult(name: target.ownerName ?? target.label, status: status))
        }
        if let volume {
            log("Free space after: \(Self.formatted(freeSpace.bytesAvailableNow(forVolumeContaining: volume)))")
        }
        return results
    }

    // MARK: - Private

    private func skipReason(for target: SQLiteVacuumTarget) -> (status: SQLiteVacuumResult.Status, detail: String)? {
        if let owner = target.ownerBundleIdentifier, runningApps.runningApps().contains(where: { $0.bundleIdentifier == owner }) {
            return (.ownerRunning, "quit \(target.ownerName ?? owner) first")
        }
        let needed = Self.requiredFreeSpaceMultiplier * (Self.fileSize(target.path) + Self.fileSize(target.path + "-wal"))
        let directory = URL(fileURLWithPath: target.path).deletingLastPathComponent()
        guard let available = freeSpace.bytesAvailableNow(forVolumeContaining: directory) else {
            return (.spaceUnknown, "free space could not be determined")
        }
        guard available >= needed else {
            return (.notEnoughSpace, "needs \(Self.formatted(needed)) free, only \(Self.formatted(available)) available")
        }
        return nil
    }

    private func run(_ target: SQLiteVacuumTarget, log: @Sendable (String) -> Void) async -> SQLiteVacuumResult.Status {
        let sizeBefore = Self.fileSize(target.path)
        let steps = SQLiteVacuumPlan.steps(dbPath: target.path)
        do {
            let check = try await processRunner.run(executablePath: sqlite3Path, arguments: steps[0], environment: nil)
            guard check.exitCode == 0 else {
                log("  ⚠ Skipped \(target.label): \(Self.describe(check)) (busy or unreadable)")
                return Self.isBusy(check) ? .inUse : .failed
            }
            guard check.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines) == "ok" else {
                log("  ⚠ Skipped \(target.label): integrity check failed")
                return .damaged
            }
            var walStillOpen = false
            for (index, step) in steps.enumerated().dropFirst() {
                let result = try await processRunner.run(executablePath: sqlite3Path, arguments: step, environment: nil)
                guard result.exitCode == 0 else {
                    log("  ⚠ \(target.label): \(Self.describe(result))")
                    // Only the last checkpoint runs after VACUUM, so by then the database is compacted.
                    return index == steps.count - 1 ? .walStillOpen : .failed
                }
                guard step.last == SQLiteVacuumPlan.truncateCheckpoint,
                      SQLiteVacuumPlan.checkpointWasBlocked(result.standardOutput) else { continue }
                // Blocked before VACUUM: the rewrite would land in a WAL that cannot be truncated.
                if index < steps.count - 1 {
                    log("  ⚠ Skipped \(target.label): another process is reading it")
                    return .inUse
                }
                walStillOpen = true
            }
            let sizeAfter = Self.fileSize(target.path)
            if walStillOpen {
                log("  ⚠ \(target.label) compacted (\(Self.formatted(sizeBefore)) → \(Self.formatted(sizeAfter))), "
                    + "but another process kept its WAL open; it shrinks once that app closes the database.")
                return .walStillOpen
            }
            log("  ✓ \(target.label) done (\(Self.formatted(sizeBefore)) → \(Self.formatted(sizeAfter))).")
            return .compacted
        } catch {
            // Catch everything: one database that cannot be opened must not abort the rest.
            log("  ⚠ \(target.label): \(error.localizedDescription)")
            return .failed
        }
    }

    /// sqlite3 exits 1 for every error, so only the message tells a busy database from an unreadable one.
    private static func isBusy(_ result: ProcessResult) -> Bool {
        result.standardError.contains("is locked")
    }

    private static func describe(_ result: ProcessResult) -> String {
        let message = result.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
        return message.isEmpty ? "sqlite3 exited with code \(result.exitCode)" : message
    }

    private static func fileSize(_ path: String) -> Int64 {
        let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value
        return size ?? 0
    }

    private static func formatted(_ bytes: Int64?) -> String {
        guard let bytes else { return "unknown" }
        return ScanReportPresenter.formatExactBytes(bytes)
    }
}
