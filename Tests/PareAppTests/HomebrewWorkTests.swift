import PareCore
import XCTest
@testable import PareApp

/// Homebrew at work without a task in Progress holds everything back, and never a run of its own.
@MainActor
final class HomebrewWorkTests: XCTestCase {
    private static let stopping = "Stopping Homebrew"

    /// Waits inside the removal until the test lets it go on.
    private final class SlowRecords: CaskRecordCleaning, @unchecked Sendable {
        private let lock = NSLock()
        private var mayEnd = false

        func finish() { lock.withLock { mayEnd = true } }
        func state(forRemovedApp path: String) async throws -> CaskRecordState { .removable(token: "paint") }
        func removeRecord(token: String, forRemovedApp path: String) async throws {
            while !lock.withLock({ mayEnd }) { try await Task.sleep(nanoseconds: 10_000_000) }
        }
    }

    private func answers(of store: AppModelStore) -> [String?] {
        [
            store.cleanup.busyCheck(), store.history.busyCheck(), store.maintenance.busyCheck(), store.maintenance.leftBehind.busyCheck(),
            store.processes.busyCheck(), store.homebrew.taskRunWaitsFor, store.apps.busyCheck(),
        ]
    }

    private func same(_ label: String?) -> [String?] { Array(repeating: label, count: 7) }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<250 where !condition() { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(condition())
    }

    private func uninstallRun() -> BrewTaskRun {
        BrewTaskRun(kind: .uninstall, runningTitle: "Uninstalling Paint from Homebrew", targets: [BrewTarget(token: "paint", isFormula: false)])
    }

    // MARK: - After the task

    func testBrewThatOutlivesItsTaskHoldsEverythingBackUntilItEnds() async throws {
        let store = SnapshotFixtures.makeModelStore()
        store.homebrew.applySnapshotOperation(.running(label: "Uninstall Casks…"), log: [], run: uninstallRun())
        let brew = store.homebrew.activity.beginOperation {}
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(store.homebrew.taskRunWaitsFor, "A run never waits for itself")
        XCTAssertNil(store.tasks.homebrewWork, "Counted once, as a task")

        store.homebrew.applySnapshotOperation(.stopped, log: [], summary: BrewRunText.stillRunningSummary, run: uninstallRun())
        XCTAssertEqual(answers(of: store), same(Self.stopping), "At once, with the Result still open")
        store.homebrew.leaveTask()
        XCTAssertNil(store.tasks.route(for: .homebrew))
        XCTAssertEqual(answers(of: store), same(Self.stopping))
        XCTAssertEqual(store.tasks.activities[.homebrew]?.label, Self.stopping, "The sidebar says so")
        XCTAssertEqual(store.tasks.workCutByQuitting, Self.stopping, "System Settings stays shut")

        store.homebrew.activity.end(brew)
        try await waitUntil { store.tasks.homebrewWork == nil }
        XCTAssertEqual(answers(of: store), same(nil))
        XCTAssertNil(store.tasks.workCutByQuitting)
    }

    func testACleanupThatDidNotStopHoldsEverythingBack() async throws {
        let store = SnapshotFixtures.makeModelStore()
        let brew = store.homebrew.activity.beginOperation {}
        let running = BrewCleanupTask().showing(.ready(BrewCleanupPreview.parse("Would remove: /a/b (1KB)"))).started()
        store.homebrew.applySnapshotCleanup(running)
        XCTAssertNil(store.homebrew.taskRunWaitsFor)
        store.homebrew.applySnapshotCleanup(running.ended(.stillRunning))
        XCTAssertEqual(answers(of: store), same(Self.stopping))
        store.homebrew.activity.end(brew)
        try await waitUntil { store.tasks.homebrewWork == nil }
    }

    // MARK: - Without a task

    func testTheRemovalOfARecordHoldsEverythingBack() {
        let store = SnapshotFixtures.makeModelStore()
        store.apps.isRemovingRecord = true
        XCTAssertEqual(answers(of: store), same("Removing Homebrew's record"))
        store.apps.isRemovingRecord = false
        XCTAssertEqual(answers(of: store), same(nil))
    }

    /// From the click on, also before Homebrew was asked, and after the Result was closed.
    func testARemovalCountsUntilItEnds() async throws {
        let records = SlowRecords()
        let apps = AppManagerViewModel(caskRecords: records, homebrewIsBusy: { false })
        apps.applySnapshotUninstall(
            apps: SnapshotFixtures.uninstallApps, selected: [], batch: SnapshotFixtures.uninstallBatch,
            outcomes: SnapshotFixtures.removedOutcomes
        )
        let app = try XCTUnwrap(SnapshotFixtures.uninstallApps.first)
        apps.homebrewRecords[app.id] = .removable(token: "paint")
        apps.removeHomebrewRecord(of: app)
        XCTAssertTrue(apps.isRemovingRecord)
        apps.uninstallBatch = nil
        XCTAssertTrue(apps.isRemovingRecord)
        records.finish()
        try await waitUntil { !apps.isRemovingRecord }
    }

    func testTheListIsNotUpdatedWhileHomebrewChangesSomething() {
        let store = SnapshotFixtures.makeModelStore()
        let brew = store.homebrew.activity.beginOperation {}
        store.homebrew.refresh()
        XCTAssertFalse(store.homebrew.isUpdatingList)
        XCTAssertEqual(store.homebrew.reloadError, "Homebrew is busy. Try again in a moment.")
        store.homebrew.activity.end(brew)
    }

    func testTheResultSaysWhatWaitsAndTheWayOut() {
        let header = BrewRunText.header(run: uninstallRun(), state: .stopped, summary: BrewRunText.stillRunningSummary)
        XCTAssertEqual(header.facts, "It may still be working.")
        XCTAssertEqual(
            BrewRunText.shownLines(run: uninstallRun(), state: .stopped, summary: BrewRunText.stillRunningSummary).dropFirst(),
            ["Other work waits until it ends.", "If it never ends, quit Pare and open it again."]
        )
        let cleanup = BrewCleanupTask().showing(.ready(BrewCleanupPreview.parse("Would remove: /a/b (1KB)"))).started().ended(.stillRunning)
        XCTAssertEqual(
            BrewCleanupText.message(cleanup), "Other work waits until it ends.\nIf it never ends, quit Pare and open it again."
        )
    }
}
