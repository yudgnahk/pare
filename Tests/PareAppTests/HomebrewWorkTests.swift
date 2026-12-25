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
        private let error: CaskRecordError?

        init(failingWith error: CaskRecordError? = nil) { self.error = error }

        func finish() { lock.withLock { mayEnd = true } }
        func state(forRemovedApp path: String) async throws -> CaskRecordState { .removable(token: "paint") }
        func removeRecord(token: String, forRemovedApp path: String) async throws {
            while !lock.withLock({ mayEnd }) { try await Task.sleep(nanoseconds: 10_000_000) }
            if let error { throw error }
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

    // MARK: - A removal that fails

    /// An uninstall Result whose record removal was just started; the box collects what the shell is told.
    private func removing(_ records: SlowRecords) throws -> (apps: AppManagerViewModel, app: InstalledApp, told: ToldFailures) {
        let apps = AppManagerViewModel(caskRecords: records, homebrewIsBusy: { false })
        let told = ToldFailures()
        apps.onRecordNotRemoved = { told.lines.append("\($0): \($1)") }
        apps.applySnapshotUninstall(
            apps: SnapshotFixtures.uninstallApps, selected: [], batch: SnapshotFixtures.uninstallBatch,
            outcomes: SnapshotFixtures.removedOutcomes
        )
        let app = try XCTUnwrap(SnapshotFixtures.uninstallApps.first)
        apps.homebrewRecords[app.id] = .removable(token: "whisper")
        apps.removeHomebrewRecord(of: app)
        return (apps, app, told)
    }

    @MainActor
    private final class ToldFailures {
        var lines: [String] = []
    }

    func testAFailureAfterDoneIsToldByTheShell() async throws {
        let records = SlowRecords(failingWith: .stillListed)
        let (apps, _, told) = try removing(records)
        apps.leaveTask()
        XCTAssertNil(apps.uninstallBatch)

        records.finish()
        try await waitUntil { !apps.isRemovingRecord }

        XCTAssertEqual(told.lines, ["Whisper: Homebrew did not remove its record."])
        XCTAssertTrue(apps.homebrewRecords.isEmpty)
    }

    func testAFailureWithTheResultOpenStaysOnItsRow() async throws {
        let records = SlowRecords(failingWith: .stillListed)
        let (apps, app, told) = try removing(records)

        records.finish()
        try await waitUntil { !apps.isRemovingRecord }

        XCTAssertEqual(apps.homebrewRecords[app.id], .failed("Homebrew did not remove its record.", token: nil))
        XCTAssertEqual(told.lines, [])
    }

    func testASuccessAfterDoneSaysNothing() async throws {
        let records = SlowRecords()
        let (apps, _, told) = try removing(records)
        apps.leaveTask()

        records.finish()
        try await waitUntil { !apps.isRemovingRecord }

        XCTAssertEqual(told.lines, [])
    }

    func testTheShellNoticeNamesTheAppAndTheReason() {
        let store = SnapshotFixtures.makeModelStore()
        store.apps.onRecordNotRemoved("Whisper", "Homebrew did not remove its record.")

        XCTAssertEqual(store.tasks.notice?.text, "Homebrew's record of Whisper was not removed.")
        XCTAssertEqual(store.tasks.notice?.detail, "Homebrew did not remove its record. See the Homebrew tab.")
        XCTAssertEqual(store.tasks.notice?.isError, true)
    }

    // MARK: - Uninstall waits

    func testAnUninstallDoesNotStartWhileARecordIsRemoved() async throws {
        typealias Kit = UninstallTestKit
        let store = SnapshotFixtures.makeModelStore()
        let uninstaller = RecordingUninstaller()
        let apps = Kit.model(apps: ["Tidepool"], uninstaller: uninstaller)
        // The store's own answer, on a model that uninstalls nothing.
        apps.busyCheck = store.apps.busyCheck
        try await Kit.openReview(apps)
        store.apps.isRemovingRecord = true

        XCTAssertEqual(apps.busyCheck().map(TaskBusyText.waiting(for:)), "Waiting for “Removing Homebrew's record”.")
        apps.confirmUninstall()
        XCTAssertEqual(apps.uninstallState, .confirming)
        XCTAssertEqual(uninstaller.calls, [])

        store.apps.isRemovingRecord = false
        apps.confirmUninstall()
        try await waitUntil { apps.uninstallState == .finished }
        XCTAssertEqual(uninstaller.calls.count, 1)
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
