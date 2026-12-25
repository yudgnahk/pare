import XCTest
import PareCore
@testable import PareApp

/// One task in Progress at a time: nothing else that moves files starts beside it, and an uninstall waits for the rest.
@MainActor
final class TaskSerialisationTests: XCTestCase {
    private typealias Kit = UninstallTestKit

    private static let label = "Upgrading 4 packages"
    private static let waiting = "Waiting for “Upgrading 4 packages”."

    /// The center holds flows weakly, so the caller keeps the returned flow.
    private func startTask(in store: AppModelStore) -> SnapshotTaskFlow {
        let flow = SnapshotTaskFlow(status: TaskStatus(
            destination: .homebrew, kind: .brewBatch, phase: .progress, label: Self.label
        ))
        store.tasks.attach(flow)
        return flow
    }

    // MARK: - The store answers for everyone

    func testEveryViewModelSeesTheTaskInProgress() {
        let store = SnapshotFixtures.makeModelStore()
        func answers() -> [String?] {
            [
                store.cleanup.busyCheck(), store.history.busyCheck(), store.maintenance.busyCheck(),
                store.processes.busyCheck(), store.homebrew.busyCheck(), store.apps.busyCheck(),
            ]
        }
        XCTAssertEqual(answers(), Array(repeating: String?.none, count: 6))

        let flow = startTask(in: store)

        XCTAssertEqual(answers(), Array(repeating: Optional(Self.label), count: 6))
        withExtendedLifetime(flow) {}
    }

    func testAReviewOrAResultStopsNothing() {
        let store = SnapshotFixtures.makeModelStore()
        store.apps.applySnapshotUninstall(
            apps: SnapshotFixtures.uninstallApps, selected: [], batch: SnapshotFixtures.uninstallBatch
        )
        XCTAssertNil(store.cleanup.busyCheck())

        store.apps.applySnapshotUninstall(
            apps: SnapshotFixtures.uninstallApps, selected: [], batch: SnapshotFixtures.uninstallBatch,
            outcomes: SnapshotFixtures.removedOutcomes
        )
        XCTAssertNil(store.cleanup.busyCheck())
    }

    func testARunningUninstallStopsTheOthersAndNotItself() {
        let store = SnapshotFixtures.makeModelStore()

        store.apps.applySnapshotUninstall(
            apps: SnapshotFixtures.uninstallApps, selected: [], batch: SnapshotFixtures.uninstallBatch, isRunning: true
        )

        XCTAssertEqual(store.cleanup.busyCheck(), "Uninstalling 1 of 2")
        XCTAssertEqual(store.homebrew.busyCheck(), "Uninstalling 1 of 2")
        XCTAssertNil(store.apps.busyCheck(), "Quit and Continue belongs to the task that runs")
    }

    func testAnUninstallWaitsForWorkWithoutATaskScreen() {
        let store = SnapshotFixtures.makeModelStore()
        XCTAssertNil(store.apps.busyCheck())

        store.cleanup.applySnapshotState(.cleaning, owner: .diskReview)
        XCTAssertEqual(store.apps.busyCheck(), "Cleaning")
        XCTAssertNil(store.history.busyCheck(), "Only a task stops the other pages")
        store.cleanup.applySnapshotState(.undoing)
        XCTAssertEqual(store.apps.busyCheck(), "Undoing the last clean")
        store.cleanup.applySnapshotState(.idle)
        XCTAssertNil(store.apps.busyCheck())

        let action = MaintenanceCatalog.restartFinder
        store.maintenance.applySnapshot(states: [action.id: .running])
        XCTAssertEqual(store.apps.busyCheck(), "Running: \(action.title)")
        store.maintenance.applySnapshot(states: [action.id: .success])
        XCTAssertNil(store.apps.busyCheck())

        // Homebrew is no outside work: its run is a task, named by the task center.
        let run = BrewTaskRun(kind: .upgrade, runningTitle: "Upgrading wget", targets: [BrewTarget(token: "wget", isFormula: true)])
        store.homebrew.applySnapshotOperation(.running(label: "Upgrade Packages…"), log: [], run: run)
        XCTAssertNil(store.tasks.outsideWork)
        XCTAssertEqual(store.apps.busyCheck(), "Upgrading wget")
        store.homebrew.applySnapshotOperation(.succeeded, log: [], run: run)
        XCTAssertNil(store.apps.busyCheck())
    }

    func testOutsideWorkNamesARestore() {
        func label(isRestoring: Bool = false) -> String? {
            OutsideWork.label(clean: .idle, isRestoring: isRestoring, maintenance: [:])
        }
        XCTAssertNil(label())
        XCTAssertEqual(label(isRestoring: true), "Restoring from History")
        XCTAssertNil(OutsideWork.label(
            clean: .done(bytesFreed: 1, skippedCount: 0), isRestoring: false, maintenance: ["x": .failed("No.")]
        ))
    }

    // MARK: - Uninstall and its follow-ups wait

    func testAnUninstallIsNotConfirmedWhileOtherWorkRuns() async throws {
        let uninstaller = RecordingUninstaller()
        let model = Kit.model(apps: ["Tidepool"], uninstaller: uninstaller)
        try await Kit.openReview(model)
        XCTAssertTrue(model.canConfirmUninstall)
        // The clean starts while the Review is open.
        model.busyCheck = { "Cleaning" }

        model.confirmUninstall()
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(model.uninstallState, .confirming)
        XCTAssertTrue(uninstaller.calls.isEmpty)

        model.busyCheck = { nil }
        model.confirmUninstall()
        XCTAssertEqual(model.uninstallState, .uninstalling)
        try await Kit.waitUntil { model.uninstallState == .finished }
    }

    func testQuitAndContinueWaits() async throws {
        let uninstaller = RecordingUninstaller(refusingOnce: ["Tidepool"])
        let model = Kit.model(apps: ["Tidepool"], uninstaller: uninstaller)
        let app = model.apps[0]
        try await Kit.openReview(model)
        model.confirmUninstall()
        try await Kit.waitUntil { model.quittableAppIDs.contains(app.id) }
        model.busyCheck = { "Cleaning" }

        model.quitAndContinue(app)
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(model.uninstallState, .finished)
        XCTAssertEqual(uninstaller.calls.count, 1)
    }

    func testRemovingTheHomebrewRecordWaitsAndSaysWhy() {
        let model = Kit.model(apps: ["Tidepool"])
        let app = model.apps[0]
        model.applySnapshotUninstall(
            apps: model.apps, selected: [], batch: UninstallBatch(apps: [app]),
            outcomes: [AppUninstallOutcome(app: app, status: .refused("No."))],
            homebrew: [app.id: .removable(token: "tidepool")]
        )
        model.busyCheck = { "Cleaning" }

        model.removeHomebrewRecord(of: app)

        XCTAssertEqual(model.homebrewRecords[app.id], .failed("Waiting for “Cleaning”.", token: "tidepool"))
    }

    // MARK: - Clean, Undo and restore wait

    func testNoCleanStartsWhileATaskIsInProgress() {
        let store = SnapshotFixtures.makeModelStore()
        let findings = SnapshotFixtures.scanReport.findings
        let flow = startTask(in: store)

        store.cleanup.request(.selected)
        XCTAssertNil(store.cleanup.pending, "Smart Scan gets no confirmation")
        store.cleanup.request(.diskReview)
        XCTAssertNil(store.cleanup.pending, "The Disk Analyzer gets none either")
        store.cleanup.confirm(.selected, findings: findings)
        store.cleanup.confirm(.diskReview, findings: findings)

        XCTAssertEqual(store.cleanup.state, .idle)
        withExtendedLifetime(flow) {}
    }

    func testAConfirmationThatWasOpenBeforeTheTaskDoesNotClean() {
        let store = SnapshotFixtures.makeModelStore()
        store.cleanup.request(.selected)
        XCTAssertEqual(store.cleanup.pending, .selected)
        let flow = startTask(in: store)

        store.cleanup.confirm(.selected, findings: SnapshotFixtures.scanReport.findings)

        XCTAssertEqual(store.cleanup.state, .confirming)
        XCTAssertEqual(store.cleanup.pending, .selected, "The confirmation stays, with its button off")
        withExtendedLifetime(flow) {}
    }

    /// The Smart Scan clean is a task: it stops every page once and is not outside work on top.
    func testASmartScanCleanIsCountedOnceAsATask() {
        let store = SnapshotFixtures.makeModelStore()

        store.cleanup.applySnapshotState(.cleaning, owner: .selected)
        store.cleanTask.applySnapshotStage(.cleaning)

        XCTAssertNil(store.tasks.outsideWork)
        XCTAssertEqual(store.tasks.running, CleanTaskModel.status(of: .cleaning))
        XCTAssertEqual(store.tasks.statuses[.smartScan]?.kind, .clean)
        XCTAssertTrue(store.tasks.activities.isEmpty)
        XCTAssertEqual(store.apps.busyCheck(), "Cleaning")
        XCTAssertEqual(store.history.busyCheck(), "Cleaning")

        store.cleanTask.applySnapshotStage(.idle)
        store.cleanup.applySnapshotState(.idle)
        XCTAssertNil(store.tasks.running)
        XCTAssertNil(store.apps.busyCheck())
    }

    /// Paths excluded anywhere reach an open Review through the scan model.
    func testAnExclusionReachesTheOpenReview() throws {
        let store = SnapshotFixtures.makeModelStore()
        store.scan.applySnapshotResults(SnapshotFixtures.scanReport, owners: SnapshotFixtures.ownerInputs)
        XCTAssertTrue(store.cleanTask.open())
        let path = try XCTUnwrap(store.cleanTask.review?.findings.first?.path)

        store.scan.applyExclusions(of: [path])

        XCTAssertEqual(store.cleanTask.review?.leftOut.map(\.finding.path), [path])
        XCTAssertEqual(store.cleanTask.review?.leftOut.map(\.reason), [.excluded])
        XCTAssertEqual(store.tasks.statuses[.smartScan]?.phase, .review)
    }

    func testNoUndoStartsWhileATaskIsInProgress() {
        let store = SnapshotFixtures.makeModelStore()
        let done = CleanupCoordinator.CleanupState.done(bytesFreed: 1, skippedCount: 0)
        store.cleanup.applySnapshotState(done, undo: SnapshotFixtures.partlyRestoredTransaction)
        XCTAssertTrue(store.cleanup.canUndo)
        let flow = startTask(in: store)

        store.cleanup.undoLastCleanup()

        XCTAssertEqual(store.cleanup.state, done)
        withExtendedLifetime(flow) {}
    }

    func testNoRestoreStartsWhileATaskIsInProgress() async throws {
        let store = SnapshotFixtures.makeModelStore()
        let record = SnapshotFixtures.partlyRestoredTransaction
        let item = try XCTUnwrap(record.items.first { $0.trashedPath != nil && $0.restoredAt == nil })
        store.history.applySnapshotTransactions([record])
        let flow = startTask(in: store)

        await store.history.restoreAll(in: record)
        XCTAssertEqual(store.history.errorMessage, Self.waiting)
        store.history.errorMessage = nil
        await store.history.restoreItem(item, in: record)

        XCTAssertEqual(store.history.errorMessage, Self.waiting)
        XCTAssertTrue(store.history.restoreReports.isEmpty)
        XCTAssertNil(store.history.restoringRecordID)
        withExtendedLifetime(flow) {}
    }
}
