import Combine
import PareCore
import XCTest
@testable import PareApp

@MainActor
final class PageActivityTests: XCTestCase {

    // MARK: - Mapping

    func testMaintenanceNamesTheOneRunningAction() {
        let action = MaintenanceCatalog.restartFinder

        XCTAssertNil(PageActivity.maintenance([:]))
        XCTAssertNil(PageActivity.maintenance([action.id: .success, "other": .failed("No.")]))
        XCTAssertEqual(PageActivity.maintenance([action.id: .running])?.label, "Running: \(action.title)")
        XCTAssertEqual(PageActivity.maintenance(["unlisted": .running])?.label, "Running a maintenance action")
        XCTAssertEqual(
            PageActivity.maintenance([action.id: .running, "other": .running])?.label, "Running 2 maintenance actions"
        )
    }

    func testMaintenanceCountsAnEject() {
        let image = SnapshotFixtures.idleDiskImage
        XCTAssertEqual(PageActivity.maintenance([:], ejecting: [image])?.label, "Ejecting \(image.name)")
        XCTAssertEqual(
            PageActivity.maintenance([MaintenanceCatalog.restartFinder.id: .running], ejecting: [image])?.label,
            "Running 2 maintenance actions"
        )
    }

    func testMaintenanceCountsCommandsOnTheirWayToTheTrash() {
        XCTAssertEqual(PageActivity.maintenance([:], isMovingCommands: true), .movingCommands)
        XCTAssertEqual(
            PageActivity.maintenance([MaintenanceCatalog.restartFinder.id: .running], isMovingCommands: true)?.label,
            "Running 2 maintenance actions"
        )
    }

    func testOnlyARunningCleanOrUndoIsActivity() {
        XCTAssertEqual(PageActivity.cleanup(.cleaning)?.label, "Cleaning")
        XCTAssertEqual(PageActivity.cleanup(.undoing)?.label, "Undoing the last clean")
        for state in [
            CleanupCoordinator.CleanupState.idle, .done(bytesFreed: 1, skippedCount: 0),
            .undone(restoredCount: 1, failedCount: 0), .error("No."),
        ] {
            XCTAssertNil(PageActivity.cleanup(state))
        }
    }

    // MARK: - Wiring, driven through the snapshot setters; no scan, brew or clean runs

    func testIdleStoreHasNoActivity() {
        XCTAssertTrue(SnapshotFixtures.makeModelStore().tasks.activities.isEmpty)
    }

    func testScanningMarksSmartScan() {
        let store = SnapshotFixtures.makeModelStore()

        store.scan.applySnapshotScanning(step: 1, completed: 0, total: 40, title: "Caches")

        XCTAssertEqual(store.tasks.activities, [.smartScan: .scanning])
    }

    func testScanProgressDoesNotPublish() {
        let store = SnapshotFixtures.makeModelStore()
        store.scan.applySnapshotScanning(step: 1, completed: 0, total: 40, title: "Caches")
        var changes = 0
        let watch = store.tasks.objectWillChange.sink { _ in changes += 1 }

        store.scan.applySnapshotScanning(step: 2, completed: 17, total: 40, title: "Developer tools")

        XCTAssertEqual(changes, 0)
        watch.cancel()
    }

    func testHomebrewListUpdateMarksHomebrewOnce() {
        let store = SnapshotFixtures.makeModelStore()
        store.homebrew.applySnapshotUpdating(line: "Updating Homebrew...")
        var changes = 0
        let watch = store.tasks.objectWillChange.sink { _ in changes += 1 }

        store.homebrew.applySnapshotUpdating(line: "Fetching the cask list")

        XCTAssertEqual(store.tasks.activities, [.homebrew: .updatingHomebrewList])
        XCTAssertEqual(changes, 0)
        watch.cancel()
    }

    func testMaintenanceRunMarksMaintenanceUntilItEnds() {
        let store = SnapshotFixtures.makeModelStore()
        let action = MaintenanceCatalog.restartFinder

        store.maintenance.applySnapshot(states: [action.id: .running])
        XCTAssertEqual(store.tasks.activities[.maintenance]?.label, "Running: \(action.title)")

        store.maintenance.applySnapshot(states: [action.id: .success])
        XCTAssertNil(store.tasks.activities[.maintenance])
    }

    /// Both cleans are tasks: each marks its row as one, never as page activity.
    func testNoCleanIsPageActivity() {
        let store = SnapshotFixtures.makeModelStore()

        for owner in [CleanOwner.selected, .diskReview] {
            store.cleanup.applySnapshotState(.cleaning, owner: owner)
            XCTAssertTrue(store.tasks.activities.isEmpty, owner.rawValue)
            store.cleanup.applySnapshotState(.undoing)
            XCTAssertTrue(store.tasks.activities.isEmpty, owner.rawValue)
            store.cleanup.applySnapshotState(.idle)
        }
    }

    func testATrayCleanMarksTheDiskAnalyzerAsATask() {
        let store = SnapshotFixtures.makeModelStore()

        store.cleanup.applySnapshotState(.cleaning, owner: .diskReview)
        store.diskClean.applySnapshotStage(.cleaning)

        XCTAssertEqual(store.tasks.statuses[.disk], CleanTaskModel.status(of: .cleaning, owner: .diskReview))
        XCTAssertNil(store.tasks.statuses[.smartScan], "The other page shows nothing of it")
        XCTAssertTrue(store.tasks.activities.isEmpty)
    }

    func testScanningMarksSmartScanDuringAnUndo() {
        let store = SnapshotFixtures.makeModelStore()

        store.cleanup.applySnapshotState(.undoing, owner: .selected)
        store.scan.applySnapshotScanning(step: 1, completed: 0, total: 40, title: "Caches")

        XCTAssertEqual(store.tasks.activities[.smartScan], .scanning)
    }

    func testLongMeasureMarksDiskAnalyzer() async throws {
        let store = SnapshotFixtures.makeModelStore()

        store.disk.applySnapshotMeasuring(SnapshotFixtures.homeURL, progress: .init(scanned: 1, total: 9))
        XCTAssertNil(store.tasks.activities[.disk])

        for _ in 0..<60 where store.tasks.activities[.disk] == nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(store.tasks.activities[.disk], .measuringFolders)
    }

    func testFeedsDoNotKeepTheStoreAlive() {
        weak var released: AppModelStore?
        autoreleasepool {
            let store = SnapshotFixtures.makeModelStore()
            store.scan.applySnapshotScanning(step: 1, completed: 0, total: 40, title: "Caches")
            released = store
        }

        XCTAssertNil(released)
    }
}
