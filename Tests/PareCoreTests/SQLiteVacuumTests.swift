import XCTest
@testable import PareCore

/// VACUUM in WAL mode can leave a `-wal` file as large as the database; the plan checkpoints around it
/// and skips databases that are corrupt, busy, owned by a running app, or too large for the free space.
final class SQLiteVacuumTests: XCTestCase {

    private static let sqlite3 = "/usr/bin/sqlite3"

    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appending(path: "pare_vacuum_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: - Plan

    func testVacuumPlanOrder() {
        XCTAssertEqual(SQLiteVacuumPlan.steps(dbPath: "/x/History.db"), [
            ["/x/History.db", "-init", "/dev/null", "PRAGMA quick_check;"],
            ["/x/History.db", "-init", "/dev/null", "PRAGMA wal_checkpoint(TRUNCATE);"],
            ["/x/History.db", "-init", "/dev/null", "VACUUM;"],
            ["/x/History.db", "-init", "/dev/null", "PRAGMA wal_checkpoint(TRUNCATE);"],
        ])
    }

    func testCheckpointBusyColumn() {
        let cases: [(output: String, blocked: Bool)] = [
            ("0|0|0\n", false), ("1|671|0\n", true), ("0|-1|-1", false), ("", false), ("10|0|0", false),
        ]
        for testCase in cases {
            XCTAssertEqual(SQLiteVacuumPlan.checkpointWasBlocked(testCase.output), testCase.blocked, testCase.output)
        }
    }

    func testBlockedCheckpointIsNeverReportedAsDone() async throws {
        // A reader holding a transaction makes TRUNCATE report busy=1 while sqlite3 still exits 0.
        let cases: [(name: String, blockedCall: Int, vacuumRuns: Bool, status: SQLiteVacuumResult.Status)] = [
            ("blocked before VACUUM", 1, false, .inUse),
            ("blocked after VACUUM", 2, true, .walStillOpen),
        ]
        for testCase in cases {
            let db = try makeDatabase("History.db", bytes: 100)
            let checkpoints = Counter()
            let runner = ScriptedProcessRunner { invocation in
                switch invocation.arguments.last {
                case "PRAGMA quick_check;": return .ok("ok")
                case "PRAGMA wal_checkpoint(TRUNCATE);":
                    return checkpoints.next() == testCase.blockedCall ? .ok("1|671|0") : .ok("0|0|0")
                default: return .ok()
                }
            }

            let (log, statuses) = await vacuum([target(db)], processRunner: runner)

            XCTAssertEqual(runner.invocations.contains { $0.arguments.last == "VACUUM;" }, testCase.vacuumRuns, testCase.name)
            XCTAssertFalse(log.contains { $0.contains("✓") }, "\(testCase.name): \(log)")
            XCTAssertEqual(statuses, [testCase.status], "\(testCase.name): \(log)")
            XCTAssertTrue(log.contains { $0.contains("another process") }, "\(testCase.name): \(log)")
        }
    }

    // MARK: - Skips

    func testSkipsWhenQuickCheckNotOK() async throws {
        let cases: [(name: String, result: ProcessResult, status: SQLiteVacuumResult.Status)] = [
            ("corrupt", .ok("*** in database main ***\nPage 5: btreeInitPage() returns error code 11"), .damaged),
            ("locked", .failure("Error: database is locked", exitCode: 5), .inUse),
            ("unopened", .failure("Error: unable to open database file", exitCode: 14), .failed),
        ]
        for testCase in cases {
            let db = try makeDatabase("\(testCase.name).db", bytes: 1000)
            let runner = ScriptedProcessRunner { invocation in
                invocation.arguments.last == "PRAGMA quick_check;" ? testCase.result : .ok()
            }

            let (log, statuses) = await vacuum([target(db)], processRunner: runner)

            XCTAssertEqual(statuses, [testCase.status], testCase.name)
            XCTAssertEqual(runner.invocations.map(\.arguments), [[db.path, "-init", "/dev/null", "PRAGMA quick_check;"]], testCase.name)
            XCTAssertTrue(log.contains { $0.contains("Skipped") }, "\(testCase.name): \(log)")
        }
    }

    func testSkipsWhenFreeSpaceBelowTwiceDbPlusWal() async throws {
        let db = try makeDatabase("Envelope Index", bytes: 1000, walBytes: 500)
        let cases: [(free: Int64?, runs: Bool, status: SQLiteVacuumResult.Status)] = [
            (2999, false, .notEnoughSpace), (3000, true, .compacted), (nil, false, .spaceUnknown),
        ]
        for testCase in cases {
            let runner = ScriptedProcessRunner { invocation in
                invocation.arguments.last == "PRAGMA quick_check;" ? .ok("ok") : .ok()
            }

            let (log, statuses) = await vacuum([target(db)], processRunner: runner, freeSpace: [testCase.free])

            XCTAssertEqual(runner.invocations.count, testCase.runs ? 4 : 0, "free \(String(describing: testCase.free)): \(log)")
            XCTAssertEqual(statuses, [testCase.status], "\(log)")
        }
    }

    func testSkipsWhenOwnerAppRunning() async throws {
        let mail = target(try makeDatabase("Envelope Index", bytes: 100), owner: ("com.apple.mail", "Mail"))
        let safari = target(try makeDatabase("History.db", bytes: 100), owner: ("com.apple.Safari", "Safari"))
        let cases: [(running: String, paths: [String], statuses: [SQLiteVacuumResult.Status])] = [
            ("com.apple.mail", [safari.path], [.ownerRunning, .compacted]),
            ("com.apple.Safari", [mail.path], [.compacted, .ownerRunning]),
        ]
        for (running, expectedPaths, expectedStatuses) in cases {
            let runner = ScriptedProcessRunner { invocation in
                invocation.arguments.last == "PRAGMA quick_check;" ? .ok("ok") : .ok()
            }

            let (log, statuses) = await vacuum([mail, safari], processRunner: runner, running: [running])

            XCTAssertEqual(Set(runner.invocations.compactMap(\.arguments.first)), Set(expectedPaths), running)
            XCTAssertEqual(statuses, expectedStatuses, running)
            XCTAssertTrue(log.contains { $0.contains("Skipped") && $0.contains("quit") }, "\(running): \(log)")
        }
    }

    // MARK: - Resilience and reporting

    func testOneDbFailureContinuesOthers() async throws {
        let first = try makeDatabase("first.db", bytes: 100)
        let second = try makeDatabase("second.db", bytes: 100)
        let runner = ScriptedProcessRunner { invocation in
            if invocation.arguments.last == "PRAGMA quick_check;" { return .ok("ok") }
            if invocation.arguments.first == first.path, invocation.arguments.last == "VACUUM;" {
                return .failure("Error: database is locked", exitCode: 5)
            }
            return .ok()
        }

        let (log, statuses) = await vacuum([target(first, label: "First"), target(second, label: "Second")], processRunner: runner)

        XCTAssertEqual(runner.invocations.filter { $0.arguments.first == second.path }.count, 4)
        XCTAssertTrue(log.contains { $0.contains("First") && $0.contains("database is locked") }, "\(log)")
        XCTAssertTrue(log.contains { $0.contains("✓") && $0.contains("Second") }, "\(log)")
        XCTAssertEqual(statuses, [.failed, .compacted])
    }

    func testLaunchFailureContinuesOthers() async throws {
        let first = try makeDatabase("first.db", bytes: 100)
        let second = try makeDatabase("second.db", bytes: 100)
        let runner = ScriptedProcessRunner { invocation in
            if invocation.arguments.first == first.path { throw ProcessRunnerError.executableNotFound(Self.sqlite3) }
            return invocation.arguments.last == "PRAGMA quick_check;" ? .ok("ok") : .ok()
        }

        let (_, statuses) = await vacuum([target(first), target(second)], processRunner: runner)

        XCTAssertEqual(statuses, [.failed, .compacted])
        XCTAssertEqual(runner.invocations.filter { $0.arguments.first == second.path }.count, 4)
    }

    func testReportsFreeSpaceBeforeAfter() async throws {
        let db = try makeDatabase("History.db", bytes: 100)
        let runner = ScriptedProcessRunner { invocation in
            invocation.arguments.last == "PRAGMA quick_check;" ? .ok("ok") : .ok()
        }
        let gigabyte: Int64 = 1_000_000_000

        let (log, _) = await vacuum([target(db)], processRunner: runner, freeSpace: [5 * gigabyte, 5 * gigabyte, 6 * gigabyte])

        let before = try XCTUnwrap(log.firstIndex { $0.hasPrefix("Free space before:") }, "\(log)")
        let after = try XCTUnwrap(log.firstIndex { $0.hasPrefix("Free space after:") }, "\(log)")
        XCTAssertLessThan(before, after)
        XCTAssertTrue(log[before].contains("5"), log[before])
        XCTAssertTrue(log[after].contains("6"), log[after])
    }

    // MARK: - Target discovery

    func testTargetsCoverMailAndSafariButNeverMessages() throws {
        let home = tmp.appending(path: "home")
        for relative in ["Library/Mail/V10/MailData/Envelope Index", "Library/Safari/History.db", "Library/Messages/chat.db"] {
            let file = home.appending(path: relative)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([0]).write(to: file)
        }

        let (targets, unreadable) = MaintenanceRunner.vacuumTargets(homeDirectory: home)

        XCTAssertEqual(targets.map(\.ownerBundleIdentifier), ["com.apple.mail", "com.apple.Safari"])
        XCTAssertFalse(targets.contains { $0.path.hasSuffix("chat.db") })
        XCTAssertEqual(unreadable, [])
    }

    // MARK: - Outcome

    func testCheckpointFailingAfterVacuumStillCountsAsCompacted() async throws {
        let db = try makeDatabase("Envelope Index", bytes: 100)
        let checkpoints = Counter()
        let runner = ScriptedProcessRunner { invocation in
            switch invocation.arguments.last {
            case "PRAGMA quick_check;": return .ok("ok")
            case "PRAGMA wal_checkpoint(TRUNCATE);":
                return checkpoints.next() == 2 ? .failure("Error: database is locked", exitCode: 5) : .ok("0|0|0")
            default: return .ok()
            }
        }

        let (log, statuses) = await vacuum([target(db)], processRunner: runner)

        XCTAssertEqual(statuses, [.walStillOpen], "\(log)")
    }

    func testOutcomeIsDoneOnlyWhenEveryDatabaseWasCompacted() {
        let cases: [(results: [(String, SQLiteVacuumResult.Status)], outcome: MaintenanceOutcome)] = [
            ([], .nothingDone("No databases found.")),
            ([("Mail", .compacted), ("Safari", .compacted)], .done),
            ([("Mail", .ownerRunning), ("Safari", .ownerRunning)], .nothingDone("Skipped Mail and Safari: still open.")),
            ([("Mail", .noAccess), ("Safari", .noAccess)], .nothingDone("Skipped Mail and Safari: no Full Disk Access.")),
            ([("Mail", .compacted), ("Safari", .ownerRunning)], .partlyDone("Skipped Safari: still open.")),
            ([("Mail", .inUse), ("Mail", .inUse), ("Safari", .damaged)],
             .nothingDone("Skipped Mail: database in use. Skipped Safari: database damaged.")),
            ([("Safari", .walStillOpen)], .partlyDone("Safari: space comes back once its database closes.")),
        ]
        for testCase in cases {
            let results = testCase.results.map { SQLiteVacuumResult(name: $0.0, status: $0.1) }
            XCTAssertEqual(SQLiteVacuumResult.outcome(of: results), testCase.outcome)
        }
    }

    func testRunnerSaysWhyNothingWasVacuumed() async throws {
        let empty = tmp.appending(path: "empty-home")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let none = try await finalEvent(home: empty)
        XCTAssertEqual(none, .finished(.nothingDone("No databases found.")))

        let blocked = tmp.appending(path: "blocked-home")
        let folders = ["Library/Mail", "Library/Safari"].map { blocked.appending(path: $0) }
        for folder in folders {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
        }
        defer {
            folders.forEach { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: $0.path) }
        }
        let denied = try await finalEvent(home: blocked)
        XCTAssertEqual(denied, .finished(.nothingDone("Skipped Mail and Safari: no Full Disk Access.")))
    }

    private func finalEvent(home: URL) async throws -> MaintenanceEvent? {
        guard FileManager.default.fileExists(atPath: Self.sqlite3) else { throw XCTSkip("sqlite3 is not installed") }
        let runner = ScriptedProcessRunner { _ in .ok() }
        let maintenance = MaintenanceRunner(processRunner: runner, homeDirectory: home, runningApps: FixedRunningAppsList(apps: []))
        var last: MaintenanceEvent?
        for try await event in maintenance.run(action: MaintenanceCatalog.vacuumDatabases) { last = event }
        XCTAssertEqual(runner.invocations, [])
        return last
    }

    func testMaintenanceRunnerUsesInjectedHome() async throws {
        guard FileManager.default.isExecutableFile(atPath: Self.sqlite3) else {
            throw XCTSkip("sqlite3 is not installed")
        }
        let home = tmp.appending(path: "home")
        let history = home.appending(path: "Library/Safari/History.db")
        try FileManager.default.createDirectory(at: history.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 100).write(to: history)
        let runner = ScriptedProcessRunner { invocation in
            invocation.arguments.last == "PRAGMA quick_check;" ? .ok("ok") : .ok()
        }
        let maintenance = MaintenanceRunner(
            processRunner: runner,
            homeDirectory: home,
            freeSpace: FixedFreeSpace([Int64.max]),
            runningApps: FixedRunningAppsList(apps: [])
        )

        for try await _ in maintenance.run(action: MaintenanceCatalog.vacuumDatabases) {}

        XCTAssertEqual(Set(runner.invocations.compactMap(\.arguments.first)), [history.path])
    }

    // MARK: - Integration (real sqlite3, temp database only)

    func testWalTruncatedOnRealDatabase() async throws {
        guard FileManager.default.isExecutableFile(atPath: Self.sqlite3) else {
            throw XCTSkip("sqlite3 is not installed")
        }
        let db = tmp.appending(path: "bloated.db")
        try runSQLite(db, """
        PRAGMA journal_mode=WAL;
        CREATE TABLE t(x BLOB);
        WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 2000)
        INSERT INTO t SELECT randomblob(1024) FROM c;
        DELETE FROM t;
        """)
        let sizeBefore = try fileSize(db)

        let (log, _) = await vacuum([target(db)], processRunner: SystemProcessRunner(), freeSpace: [Int64.max])

        let wal = db.path + "-wal"
        let walSize = FileManager.default.fileExists(atPath: wal) ? try fileSize(URL(fileURLWithPath: wal)) : 0
        XCTAssertEqual(walSize, 0, "WAL must be truncated after VACUUM: \(log)")
        XCTAssertLessThan(try fileSize(db), sizeBefore / 4, "VACUUM should shrink the emptied database: \(log)")
    }

    // MARK: - Helpers

    private func makeDatabase(_ name: String, bytes: Int, walBytes: Int? = nil) throws -> URL {
        let dir = tmp.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let db = dir.appending(path: name)
        try Data(repeating: 1, count: bytes).write(to: db)
        if let walBytes {
            try Data(repeating: 2, count: walBytes).write(to: URL(fileURLWithPath: db.path + "-wal"))
        }
        return URL(fileURLWithPath: db.path)
    }

    private func target(
        _ db: URL,
        label: String? = nil,
        owner: (bundleIdentifier: String, name: String)? = nil
    ) -> SQLiteVacuumTarget {
        SQLiteVacuumTarget(
            label: label ?? db.lastPathComponent,
            path: db.path,
            ownerBundleIdentifier: owner?.bundleIdentifier,
            ownerName: owner?.name
        )
    }

    private func vacuum(
        _ targets: [SQLiteVacuumTarget],
        processRunner: any ProcessRunning,
        freeSpace: [Int64?] = [Int64.max],
        running: Set<String> = []
    ) async -> (log: [String], statuses: [SQLiteVacuumResult.Status]) {
        let log = LogCollector()
        let runner = SQLiteVacuumRunner(
            processRunner: processRunner,
            freeSpace: FixedFreeSpace(freeSpace),
            runningApps: FixedRunningAppsList(apps: running.map { RunningApp(bundleIdentifier: $0, name: $0) }),
            sqlite3Path: Self.sqlite3
        )
        let results = await runner.vacuum(targets) { log.append($0) }
        return (log.lines, results.map(\.status))
    }

    private func runSQLite(_ db: URL, _ sql: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.sqlite3)
        process.arguments = [db.path, sql]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    /// Reads attributes fresh: `URL.resourceValues` caches per instance and would return the pre-VACUUM size.
    private func fileSize(_ url: URL) throws -> Int64 {
        let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber
        return size?.int64Value ?? 0
    }
}

/// Returns the queued values in order, repeating the last one. Purgeable space is always plenty: VACUUM must not count it.
private final class FixedFreeSpace: VolumeFreeSpaceProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int64?]

    init(_ values: [Int64?]) {
        self.values = values
    }

    func freeSpace(forVolumeContaining url: URL) -> VolumeFreeSpace? {
        VolumeFreeSpace(
            importantUsageBytes: Int64.max,
            availableBytes: lock.withLock { values.count > 1 ? values.removeFirst() : values.first ?? nil }
        )
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    /// 1 on the first call, then 2, 3, …
    func next() -> Int {
        lock.withLock { value += 1; return value }
    }
}

private final class LogCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    var lines: [String] { lock.withLock { stored } }

    func append(_ line: String) {
        lock.withLock { stored.append(line) }
    }
}
