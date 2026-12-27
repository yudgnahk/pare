import AppKit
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

        let action = MaintenanceCatalog.restartFinder
        store.maintenance.applySnapshot(states: [action.id: .running])
        XCTAssertEqual(store.apps.busyCheck(), "Running: \(action.title)")
        XCTAssertNil(store.history.busyCheck(), "Only a task stops the other pages")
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

    func testEveryMaintenanceActionIsOutsideWorkWhileItRuns() {
        for action in MaintenanceCatalog.all {
            XCTAssertEqual(
                OutsideWork.label(isRestoring: false, maintenance: [action.id: .running]), "Running: \(action.title)"
            )
            XCTAssertNil(OutsideWork.label(isRestoring: false, maintenance: [action.id: .stopped("Later.")]))
        }
    }

    func testAnEjectIsOutsideWorkWhileItRuns() {
        let store = SnapshotFixtures.makeModelStore()
        let image = SnapshotFixtures.idleDiskImage

        store.maintenance.leftBehind.applySnapshot(images: [], commands: [], ejecting: [image])
        XCTAssertEqual(store.apps.busyCheck(), "Ejecting \(image.name)")
        XCTAssertNil(store.history.busyCheck(), "Only a task stops the other pages")
        XCTAssertEqual(store.tasks.activities[.maintenance]?.label, "Ejecting \(image.name)")

        store.maintenance.leftBehind.applySnapshot(images: [], commands: [])
        XCTAssertNil(store.apps.busyCheck())
        XCTAssertNil(store.tasks.activities[.maintenance])
    }

    func testMovingCommandsIsOutsideWorkWhileItRuns() {
        let store = SnapshotFixtures.makeModelStore()
        let commands = SnapshotFixtures.leftoverCommands
        let label = "Moving commands to the Trash"

        store.maintenance.leftBehind.applySnapshot(images: [], commands: commands, removing: [commands[0]])
        XCTAssertEqual(store.apps.busyCheck(), label)
        XCTAssertNil(store.history.busyCheck(), "Only a task stops the other pages")
        XCTAssertEqual(store.tasks.activities[.maintenance]?.label, label)

        store.maintenance.leftBehind.applySnapshot(images: [], commands: commands)
        XCTAssertNil(store.apps.busyCheck())
        XCTAssertNil(store.tasks.activities[.maintenance])
    }

    func testOutsideWorkNamesARestore() {
        func label(isRestoring: Bool = false) -> String? {
            OutsideWork.label(isRestoring: isRestoring, maintenance: [:])
        }
        XCTAssertNil(label())
        XCTAssertEqual(label(isRestoring: true), "Restoring from History")
        XCTAssertNil(OutsideWork.label(isRestoring: false, maintenance: ["x": .failed("No.")]))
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

        store.cleanup.confirm(.selected, reportOnly: .none, findings: findings)
        store.cleanup.confirm(.diskReview, reportOnly: .none, findings: findings)

        XCTAssertEqual(store.cleanup.state, .idle)
        withExtendedLifetime(flow) {}
    }

    /// Fills the tray with the first cleanable finding of the canned scan and returns its path.
    private func fillTray(of store: AppModelStore) throws -> String {
        store.scan.applySnapshotResults(SnapshotFixtures.scanReport, owners: SnapshotFixtures.ownerInputs)
        let finding = try XCTUnwrap(SnapshotFixtures.scanReport.findings.first { $0.riskLevel == .safe })
        let url = URL(fileURLWithPath: finding.path)
        store.disk.addToReview(DiskEntry(
            id: finding.path, url: url, name: url.lastPathComponent, isDirectory: true, isPackage: false,
            sizeBytes: finding.sizeBytes, itemCount: 1, modified: nil, kind: .folder
        ))
        XCTAssertEqual(store.disk.reviewTrayFindings.map(\.path), [finding.path])
        return finding.path
    }

    func testAReviewThatWasOpenBeforeTheTaskDoesNotClean() throws {
        let store = SnapshotFixtures.makeModelStore()
        _ = try fillTray(of: store)
        XCTAssertTrue(store.cleanTask.open())
        XCTAssertTrue(store.diskClean.open())
        let flow = startTask(in: store)

        store.cleanTask.start()
        store.diskClean.start()

        XCTAssertEqual(store.cleanup.state, .idle)
        XCTAssertEqual(store.cleanup.cleanSerial, 0)
        XCTAssertEqual(store.cleanTask.phase, .review, "The Review stays, with its button off")
        XCTAssertEqual(store.diskClean.phase, .review)
        XCTAssertEqual(store.diskClean.waitingFor, Self.label)
        XCTAssertEqual(store.disk.reviewTrayCount, 1)
        withExtendedLifetime(flow) {}
    }

    /// The tray's clean is a task as well: it stops every page once and is not outside work on top.
    func testATrayCleanIsCountedOnceAsATask() {
        let store = SnapshotFixtures.makeModelStore()

        store.cleanup.applySnapshotState(.cleaning, owner: .diskReview)
        XCTAssertNil(store.tasks.outsideWork)
        store.diskClean.applySnapshotStage(.cleaning)

        XCTAssertNil(store.tasks.outsideWork)
        XCTAssertEqual(store.tasks.running, CleanTaskModel.status(of: .cleaning, owner: .diskReview))
        XCTAssertEqual(store.tasks.statuses[.disk]?.kind, .diskReview)
        XCTAssertEqual(store.apps.busyCheck(), "Cleaning")
        XCTAssertEqual(store.history.busyCheck(), "Cleaning")
        let quitting = QuitKit(center: store.tasks)
        XCTAssertEqual(quitting.guardian.reply(), .terminateCancel)
        XCTAssertEqual(store.tasks.quitQuestion(in: .disk)?.step, .movingFiles)
        quitting.pressSafe()

        store.diskClean.applySnapshotStage(.undoing)
        XCTAssertEqual(store.apps.busyCheck(), "Undoing the last clean")
        XCTAssertEqual(quitting.guardian.reply(), .terminateCancel)
        XCTAssertEqual(store.tasks.quitQuestion(in: .disk)?.step, .movingFiles)

        store.diskClean.applySnapshotStage(.idle)
        store.cleanup.applySnapshotState(.idle)
        XCTAssertNil(store.tasks.running)
        XCTAssertNil(store.apps.busyCheck())
    }

    func testAScanAskedForElsewhereClosesTheSubPageOfSmartScanOnly() {
        let store = SnapshotFixtures.makeModelStore()
        store.tasks.open(.attention, in: .smartScan)
        store.tasks.open(.exclusions, in: .settings)
        var starts = 0

        store.runSmartScanFromOtherPage { starts += 1 }

        XCTAssertEqual(starts, 1)
        XCTAssertNil(store.tasks.route(for: .smartScan))
        XCTAssertEqual(store.tasks.pages[.settings], .exclusions)
    }

    func testARefusedScanLeavesTheTaskAndItsSubPageAsTheyAre() throws {
        let store = SnapshotFixtures.makeModelStore()
        _ = try fillTray(of: store)
        XCTAssertTrue(store.diskClean.open())
        store.tasks.open(.attention, in: .smartScan)
        var starts = 0

        store.runSmartScanFromOtherPage { starts += 1 }

        XCTAssertEqual(starts, 0)
        XCTAssertEqual(store.tasks.pages[.smartScan], .attention)
        XCTAssertEqual(store.tasks.statuses[.disk]?.phase, .review)
        store.diskClean.leaveTask()
    }

    /// The tray's Review needs the rows as they are, as the Smart Scan clean's does.
    func testAScanAskedForFromTheDiskAnalyzerIsRefusedWhileTheTraysReviewIsOpen() throws {
        let store = SnapshotFixtures.makeModelStore()
        let path = try fillTray(of: store)
        XCTAssertTrue(store.diskClean.open())

        store.runSmartScanFromOtherPage()

        XCTAssertEqual(store.scan.state, .success, "No scan started")
        XCTAssertEqual(store.tasks.notice?.text, "Finish or cancel the clean to scan again.")
        XCTAssertEqual(store.tasks.notice?.isError, false)
        XCTAssertEqual(store.diskClean.review?.findings.map(\.path), [path])
        XCTAssertEqual(store.tasks.statuses[.disk]?.phase, .review)
        XCTAssertNil(store.tasks.statuses[.smartScan], "The Review covers only its own page")
        store.diskClean.leaveTask()
    }

    func testAnExclusionReachesTheOpenReviewOfTheTray() throws {
        let store = SnapshotFixtures.makeModelStore()
        let path = try fillTray(of: store)
        XCTAssertTrue(store.diskClean.open())

        store.scan.applyExclusions(of: [path])

        XCTAssertEqual(store.diskClean.review?.leftOut.map(\.finding.path), [path])
        XCTAssertEqual(store.diskClean.review?.leftOut.map(\.reason), [.excluded])
        XCTAssertEqual(store.disk.reviewTrayCount, 0)
        XCTAssertEqual(store.tasks.statuses[.disk]?.phase, .review)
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
