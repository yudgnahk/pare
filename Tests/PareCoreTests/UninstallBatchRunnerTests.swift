import XCTest
@testable import PareCore

/// Runs batches through the real `AppUninstaller` in a temp home with a fake Trash.
final class UninstallBatchRunnerTests: XCTestCase {

    // MARK: - Fixtures

    private var root: URL!
    private var library: URL { root.appendingPathComponent("home/Library") }
    private var store: CleanupTransactionStore {
        CleanupTransactionStore(directory: root.appendingPathComponent("transactions"))
    }

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("UninstallBatchRunner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("trash"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private struct StubRunningApps: RunningAppsProviding {
        let apps: [RunningApp]
        func runningApps() -> [RunningApp] { apps }
    }

    private struct NoAppCopies: AppCopyLocating {
        func appURLs(forBundleID bundleID: String) -> [URL] { [] }
    }

    private struct NoLaunchAgents: LaunchAgentUnloading {
        func unload(plistAt url: URL) async -> LaunchAgentUnloadOutcome { .notLoaded }
    }

    private actor OutcomeLog {
        private(set) var names: [String] = []
        func append(_ outcome: AppUninstallOutcome) { names.append(outcome.app.name) }
    }

    private func makeUninstaller(running: [String] = []) -> AppUninstaller {
        let trash = root.appendingPathComponent("trash")
        return AppUninstaller(
            home: root.appendingPathComponent("home"),
            systemLibrary: root.appendingPathComponent("system-library"),
            launchAgents: NoLaunchAgents(),
            runningApps: StubRunningApps(apps: running.map { RunningApp(bundleIdentifier: $0, name: $0) }),
            openFiles: CountingSnapshotProvider(snapshot: .nothingOpen),
            appCopies: NoAppCopies(),
            exclusions: { .empty },
            trashItem: { url in
                let destination = trash.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
                try FileManager.default.moveItem(at: url, to: destination)
                return destination
            },
            transactionStore: store
        )
    }

    private func makeApp(_ name: String, bundleID: String, folder: String = "Applications") throws -> InstalledApp {
        let url = root.appendingPathComponent("\(folder)/\(name).app")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return InstalledApp(
            name: name, bundleID: bundleID, version: "1", buildVersion: "1", path: url.path, sizeBytes: 10,
            installDate: nil, lastUsed: nil, isMAS: false, isSystemApp: false
        )
    }

    private func makeCache(_ bundleID: String) throws -> URL { try makeFolder("Caches/\(bundleID)") }

    private func makeFolder(_ relative: String) throws -> URL {
        let url = library.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url.appendingPathComponent("data.bin"))
        return url
    }

    /// Discovers leftovers the way the view model does.
    private func checkedBatch(_ apps: [InstalledApp], _ uninstaller: AppUninstaller) -> UninstallBatch {
        let batch = UninstallBatch(apps: apps)
        return apps.reduce(batch) { current, app in
            let scope = batch.scope(for: app, installedApps: apps)
            let found = uninstaller.findLeftovers(
                for: app, otherBundleIDs: scope.otherBundleIDs, otherCopyPaths: scope.otherCopyPaths
            )
            return current.receiving(found, forApp: app.id, batchID: batch.id)
        }
    }

    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    /// Says "go on" a fixed number of times, then stop.
    private final class StopAfter: @unchecked Sendable {
        private let lock = NSLock()
        private var left: Int
        init(_ apps: Int) { left = apps }

        func next() -> Bool {
            lock.withLock {
                left -= 1
                return left >= 0
            }
        }
    }

    private func runThree(stoppingAfter count: Int) async throws -> (apps: [InstalledApp], outcomes: [AppUninstallOutcome]) {
        let apps = try ["One", "Two", "Three"].map { try makeApp($0, bundleID: "com.test.\($0.lowercased())") }
        let uninstaller = makeUninstaller()
        let stop = StopAfter(count)
        let outcomes = await UninstallBatchRunner(uninstaller: uninstaller).run(
            checkedBatch(apps, uninstaller).requests(installedApps: apps), shouldContinue: { stop.next() }
        )
        return (apps, outcomes)
    }

    // MARK: - Tests

    func testRunningAppIsRefusedWhileTheOthersAreUninstalled() async throws {
        let apps = try [
            makeApp("One", bundleID: "com.test.one"),
            makeApp("Busy", bundleID: "com.test.busy"),
            makeApp("Three", bundleID: "com.test.three"),
        ]
        let caches = try apps.map { try makeCache($0.bundleID ?? "") }
        let uninstaller = makeUninstaller(running: ["com.test.busy"])
        let log = OutcomeLog()

        let outcomes = await UninstallBatchRunner(uninstaller: uninstaller)
            .run(checkedBatch(apps, uninstaller).requests(installedApps: apps)) { await log.append($0) }

        XCTAssertEqual(outcomes.map(\.isAppRemoved), [true, false, true])
        XCTAssertEqual(outcomes[1].message, "Quit Busy before uninstalling it.")
        XCTAssertEqual(apps.map { exists($0.path) }, [false, true, false])
        XCTAssertEqual(caches.map { exists($0.path) }, [false, true, false])
        let reported = await log.names
        XCTAssertEqual(reported, ["One", "Busy", "Three"])
        XCTAssertEqual(
            Set(try store.loadAll().map(\.profileName)), ["Uninstall One", "Uninstall Three"], "one record per removed app"
        )

        let summary = UninstallSummary(outcomes)
        XCTAssertEqual(summary.trashedItems, 4)
        XCTAssertEqual(summary.problems, 1)
        XCTAssertTrue(summary.needsReport)
    }

    func testStoppedBeforeTheFirstAppNothingMoves() async throws {
        let (apps, outcomes) = try await runThree(stoppingAfter: 0)

        XCTAssertEqual(outcomes.map(\.wasStopped), [true, true, true])
        XCTAssertEqual(outcomes.map(\.message), Array(repeating: "Stopped before this app. Nothing was removed.", count: 3))
        XCTAssertEqual(apps.map { exists($0.path) }, [true, true, true])
        XCTAssertTrue(try store.loadAll().isEmpty, "a stopped app writes no record")
        XCTAssertEqual(UninstallSummary(outcomes).trashedItems, 0)
    }

    func testStoppedBetweenAppsTheFirstIsWholeAndTheRestStay() async throws {
        let (apps, outcomes) = try await runThree(stoppingAfter: 1)

        XCTAssertEqual(outcomes.map(\.isAppRemoved), [true, false, false])
        XCTAssertEqual(outcomes.map(\.wasStopped), [false, true, true])
        XCTAssertNil(outcomes[1].refusal)
        XCTAssertEqual(apps.map { exists($0.path) }, [false, true, true])
        XCTAssertEqual(try store.loadAll().map(\.profileName), ["Uninstall One"])
        XCTAssertEqual(outcomes.map(\.app.name), ["One", "Two", "Three"], "every app gets an outcome, in order")
    }

    func testAStopAfterTheLastAppChangesNothing() async throws {
        let (apps, outcomes) = try await runThree(stoppingAfter: 3)

        XCTAssertEqual(outcomes.map(\.isAppRemoved), [true, true, true])
        XCTAssertEqual(outcomes.map(\.wasStopped), [false, false, false])
        XCTAssertEqual(apps.map { exists($0.path) }, [false, false, false])
    }

    func testEveryListedLeftoverThatStaysIsKeptTickedOrNot() async throws {
        let app = try makeApp("Foo", bundleID: "com.test.foo")
        let cache = try makeCache("com.test.foo")
        let data = try makeFolder("Application Support/com.test.foo")
        let shared = try makeFolder("Group Containers/TEAM.com.test.foo")
        let gone = AppLeftover(path: library.path + "/Logs/com.test.foo", sizeBytes: 1, category: .logs)
        let uninstaller = makeUninstaller()
        let checked = checkedBatch([app], uninstaller)
        let found = checked.items[0].leftovers ?? []
        let batch = checked.receiving(found + [gone], forApp: app.id, batchID: checked.id)

        let outcomes = await UninstallBatchRunner(uninstaller: uninstaller).run(batch.requests(installedApps: [app]))

        let kept = Dictionary(uniqueKeysWithValues: outcomes[0].kept.map { ($0.path, $0.reason) })
        XCTAssertEqual(kept, [data.path: "Kept by your choice", shared.path: "Shared with related apps"])
        XCTAssertEqual(outcomes[0].message, "Moved to Trash · 2 items kept")
        XCTAssertFalse(exists(cache.path))
        XCTAssertTrue(outcomes[0].isClean, "nothing that was ticked stayed")
        XCTAssertTrue(UninstallSummary(outcomes).needsReport, "the sheet stays open to name what was kept")
    }

    func testTwoCopiesOfOneAppBothGoButTheirDataStays() async throws {
        let first = try makeApp("Foo", bundleID: "com.test.foo")
        let second = try makeApp("Foo", bundleID: "com.test.foo", folder: "Other")
        let cache = try makeCache("com.test.foo")
        let uninstaller = makeUninstaller()
        let batch = checkedBatch([first, second], uninstaller).applyingToAll(.removeFoundData)
        XCTAssertTrue(batch.items.allSatisfy { $0.tickedLeftovers.isEmpty })

        let outcomes = await UninstallBatchRunner(uninstaller: uninstaller).run(batch.requests(installedApps: [first, second]))

        XCTAssertEqual(outcomes.map(\.isAppRemoved), [true, true])
        XCTAssertTrue(exists(cache.path))
    }

    /// Even a leftover ticked by mistake stays: the paths of both copies were fixed before the first move.
    func testSecondCopyStillProtectsDataAfterTheFirstIsGone() async throws {
        let first = try makeApp("Foo", bundleID: "com.test.foo")
        let second = try makeApp("Foo", bundleID: "com.test.foo", folder: "Other")
        let cache = try makeCache("com.test.foo")
        let ticked = AppLeftover(path: cache.path, sizeBytes: 1, category: .caches)
        let empty = UninstallBatch(apps: [first, second])
        let batch = [first, second].reduce(empty) { $0.receiving([ticked], forApp: $1.id, batchID: empty.id) }

        let outcomes = await UninstallBatchRunner(uninstaller: makeUninstaller())
            .run(batch.requests(installedApps: [first, second]))

        XCTAssertEqual(outcomes.map(\.isAppRemoved), [true, true])
        XCTAssertEqual(outcomes.map { $0.kept.map(\.path) }, [[cache.path], [cache.path]])
        XCTAssertEqual(outcomes[1].message, "Moved to Trash · 1 item kept")
        XCTAssertTrue(exists(cache.path))
    }
}
