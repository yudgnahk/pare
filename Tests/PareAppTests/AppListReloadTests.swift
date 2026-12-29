import PareCore
import XCTest
@testable import PareApp

/// Lists apps from a script; every scan waits until the test lets it end.
private final class ScriptedAppScan: @unchecked Sendable {
    private let lock = NSLock()
    private let lists: [[InstalledApp]]
    private var startedCount = 0
    private var endedCount = 0
    private var released: Set<Int> = []

    init(_ lists: [[InstalledApp]]) { self.lists = lists }

    var started: Int { lock.withLock { startedCount } }
    var ended: Int { lock.withLock { endedCount } }
    func release(_ index: Int) { lock.withLock { _ = released.insert(index) } }

    func scan() async -> [InstalledApp] {
        let index = lock.withLock { () -> Int in
            startedCount += 1
            return startedCount - 1
        }
        while !lock.withLock({ released.contains(index) }) {
            // Detached: a cancelled scan goes on, as the real one does.
            await Task.detached { try? await Task.sleep(nanoseconds: 5_000_000) }.value
        }
        lock.withLock { endedCount += 1 }
        return lists[min(index, lists.count - 1)]
    }
}

/// A scan that began before files moved must not bring the older list back.
@MainActor
final class AppListReloadTests: XCTestCase {
    private typealias Kit = UninstallTestKit

    private let tidepool = Kit.app("Tidepool")
    private let lumen = Kit.app("Lumen")

    private func makeModel(
        _ scan: ScriptedAppScan, uninstaller: RecordingUninstaller = RecordingUninstaller(savingRecords: true)
    ) -> AppManagerViewModel {
        let model = AppManagerViewModel(
            leftoverFinder: { app, _, _ in UninstallTestKit.leftovers(of: app) },
            batchRunner: UninstallBatchRunner(uninstaller: uninstaller),
            bundleState: { _ in .movable },
            processQuitter: WillingQuitter(),
            caskRecords: NoCaskRecords(),
            homebrewIsBusy: { false },
            scanApps: { await scan.scan() }
        )
        model.apps = [tidepool, lumen]
        model.loadState = .loaded
        return model
    }

    private func names(_ model: AppManagerViewModel) -> [String] { model.apps.map(\.name) }

    /// Lets a scan end and gives the model time to take, or drop, its answer.
    private func end(_ index: Int, of scan: ScriptedAppScan) async throws {
        let before = scan.ended
        scan.release(index)
        try await Kit.waitUntil { scan.ended > before }
        try await Task.sleep(nanoseconds: 100_000_000)
    }

    private func finishReload(_ model: AppManagerViewModel) async throws {
        try await Kit.waitUntil { model.loadState == .loaded }
        XCTAssertFalse(model.needsReload)
    }

    func testAnAppRemovedDuringAScanStaysOutOfTheList() async throws {
        let scan = ScriptedAppScan([[tidepool, lumen], [lumen]])
        let model = makeModel(scan)
        model.loadApps()
        try await Kit.waitUntil { scan.started == 1 }
        model.requestUninstall(for: tidepool)
        try await Kit.waitUntil { model.canConfirmUninstall }
        model.confirmUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }

        try await end(0, of: scan)
        XCTAssertEqual(names(model), ["Lumen"])
        XCTAssertEqual(scan.started, 1, "the new scan waits for Done")

        model.leaveTask()
        try await Kit.waitUntil { scan.started == 2 }
        try await end(1, of: scan)
        try await finishReload(model)
        XCTAssertEqual(names(model), ["Lumen"])
    }

    func testTheScanOfAnUndoDoesNotBringBackAnAppRemovedAfterIt() async throws {
        let scan = ScriptedAppScan([[tidepool, lumen], [tidepool]])
        let model = makeModel(scan, uninstaller: RecordingUninstaller(refusingOnce: ["Lumen"], savingRecords: true))
        let restored = tidepool.path
        model.restoreRecord = { _, _ in
            .report(RestoreReport(result: RestoreResult(
                restored: [restored], failed: [], record: CleanupTransaction(profileName: "Uninstall", isDryRun: false, items: []),
                recordSaveError: nil
            )))
        }
        try await Kit.openReview(model)
        model.confirmUninstall()
        try await Kit.waitUntil { model.quittableAppIDs.contains(self.lumen.id) }
        model.undoUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished && scan.started == 1 }

        model.quitAndContinue(lumen)
        try await Kit.waitUntil { model.uninstallState == .finished }
        try await end(0, of: scan)

        XCTAssertEqual(names(model), ["Tidepool"])
        model.leaveTask()
        try await Kit.waitUntil { scan.started == 2 }
        try await end(1, of: scan)
        try await finishReload(model)
        XCTAssertEqual(names(model), ["Tidepool"])
    }

    func testNoScanStartsWhileFilesMoveAndOneFollows() async throws {
        let scan = ScriptedAppScan([[lumen]])
        let uninstaller = RecordingUninstaller(held: true)
        let model = makeModel(scan, uninstaller: uninstaller)
        model.requestUninstall(for: tidepool)
        try await Kit.waitUntil { model.canConfirmUninstall }
        model.confirmUninstall()

        model.loadApps()

        XCTAssertEqual(model.loadState, .loaded)
        XCTAssertTrue(model.needsReload)
        uninstaller.release()
        try await Kit.waitUntil { model.uninstallState == .finished }
        XCTAssertEqual(scan.started, 0)
        model.leaveTask()
        try await Kit.waitUntil { scan.started == 1 }
        try await end(0, of: scan)
        try await finishReload(model)
    }

    func testAListMarkedStaleDuringItsScanIsReadAgain() async throws {
        let scan = ScriptedAppScan([[tidepool, lumen], [lumen]])
        let model = makeModel(scan)
        model.loadApps()
        try await Kit.waitUntil { scan.started == 1 }

        // A clean elsewhere removed an app copy; then the user opens Apps.
        model.markStale()
        model.loadIfNeeded()
        try await Kit.waitUntil { scan.started == 2 }
        try await end(1, of: scan)
        try await end(0, of: scan)

        try await finishReload(model)
        XCTAssertEqual(names(model), ["Lumen"])
    }

    func testClosingATaskWithNothingStaleReadsNothing() async throws {
        let scan = ScriptedAppScan([[]])
        let model = makeModel(scan)
        try await Kit.openReview(model)

        model.leaveTask()
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(scan.started, 0)
    }
}
