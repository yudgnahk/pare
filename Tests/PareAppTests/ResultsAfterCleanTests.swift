import Combine
import XCTest
import PareCore
@testable import PareApp

/// Which screen Smart Scan shows around a clean and a cancelled scan, and what may still be cleaned there.
@MainActor
final class ResultsAfterCleanTests: XCTestCase {

    private let cache = "/nonexistent/pare-after-clean/Library/Caches/com.acme.one/blob"
    private let hotCache = "/nonexistent/pare-after-clean/Library/Caches/com.acme.two/blob"

    private var report: ScanReport {
        let findings = [cache, hotCache].map {
            ScanFinding(category: .userCaches, riskLevel: .safe, reason: "test", path: $0, sizeBytes: 100, lastUsed: nil, confidence: 1)
        }
        return ScanReport(
            findings: findings,
            summaries: [ScanCategorySummary(category: .userCaches, reclaimableBytes: 200, fileCount: 2)]
        )
    }

    private func loaded(labels: [String: CacheActivityLabel] = [:]) -> ScanDashboardViewModel {
        let vm = ScanDashboardViewModel(cacheActivityLabeler: { _ in labels }, projectActivityLabeler: { _ in [:] })
        vm.applySnapshotResults(report)
        return vm
    }

    private func startScan(_ vm: ScanDashboardViewModel) {
        vm.applySnapshotScanning(step: 1, completed: 1, total: 36, title: "Scanning")
    }

    private func finishClean(_ vm: ScanDashboardViewModel) {
        vm.cleanup.applySnapshotState(.done(bytesFreed: 100, skippedCount: 0), outcome: .empty, undo: SnapshotFixtures.partlyRestoredTransaction)
        vm.applySnapshotCleaned()
        startScan(vm)
    }

    private func assertNothingCanBeCleaned(_ vm: ScanDashboardViewModel, line: UInt = #line) {
        XCTAssertFalse(vm.canRequestCleanup, line: line)
        XCTAssertFalse(CleanTaskModel(cleanup: vm.cleanup, scan: vm).open(), line: line)
    }

    func testOldRowsAreGoneUntilTheRescanEnds() {
        let vm = loaded()
        XCTAssertEqual(vm.screen, .results)

        finishClean(vm)
        XCTAssertEqual(vm.screen, .start, "the start screen draws the rescan")
        XCTAssertTrue(vm.isScanning)
        assertNothingCanBeCleaned(vm)

        vm.applySnapshotResults(report)
        XCTAssertEqual(vm.screen, .results)
        XCTAssertFalse(vm.areResultsOutdated)
        // The coordinator still holds the clean's result: only a clean that runs keeps the next one waiting.
        XCTAssertEqual(vm.cleanup.state, .done(bytesFreed: 100, skippedCount: 0))
        XCTAssertTrue(vm.canRequestCleanup)
    }

    func testCancelAfterACleanShowsTheStartAndOffersNoOldRow() {
        let vm = loaded()
        finishClean(vm)

        vm.cancelScan()

        XCTAssertEqual(vm.screen, .start)
        XCTAssertTrue(vm.cleanup.canUndo, "the Result on the task screen keeps its Undo")
        XCTAssertFalse(vm.isScanning)
        assertNothingCanBeCleaned(vm)

        vm.cleanup.dismissResult()
        XCTAssertEqual(vm.screen, .start)
        assertNothingCanBeCleaned(vm)
    }

    /// A second cancel must not bring back rows the first one left behind.
    func testOutdatedRowsNeverReturnThroughAnotherCancelledScan() {
        let vm = loaded()
        finishClean(vm)
        vm.cancelScan()
        vm.cleanup.dismissResult()

        startScan(vm)
        XCTAssertEqual(vm.screen, .start)
        vm.cancelScan()

        XCTAssertEqual(vm.screen, .start)
        assertNothingCanBeCleaned(vm)
    }

    func testCancellingAnOrdinaryRescanKeepsResultsAndSelection() {
        let vm = loaded()
        vm.toggleSelection(path: cache)
        let bytes = vm.selectedCandidatesBytes

        startScan(vm)
        XCTAssertEqual(vm.screen, .results)
        vm.cancelScan()

        XCTAssertEqual(vm.screen, .results)
        XCTAssertEqual(vm.state, .success)
        XCTAssertEqual(vm.selectedCandidatesBytes, bytes)
        XCTAssertTrue(vm.canRequestCleanup)
    }

    func testCancellingTheFirstScanGoesBackToTheStart() {
        let vm = ScanDashboardViewModel()
        startScan(vm)
        XCTAssertEqual(vm.screen, .start)

        vm.cancelScan()

        XCTAssertEqual(vm.state, .idle)
        XCTAssertEqual(vm.screen, .start)
    }

    /// A rescan started before the labels landed drops them; the kept results must not be cleaned without new ones.
    func testKeptResultsWaitForTheLabelsTheRescanDropped() async {
        let vm = loaded(labels: [hotCache: CacheActivityLabel(activity: .hot, newestEntryDate: Date())])
        vm.applySnapshotLabelingCacheActivity()
        startScan(vm)

        vm.cancelScan()

        assertNothingCanBeCleaned(vm)
        XCTAssertNil(vm.findingsToClean(for: .selected))
        let labeled = expectation(description: "labels landed")
        let subscription = vm.$isLabelingCacheActivity.first { !$0 }.sink { _ in labeled.fulfill() }
        await fulfillment(of: [labeled], timeout: 10)
        subscription.cancel()

        XCTAssertTrue(vm.canRequestCleanup)
        XCTAssertFalse(vm.isSelected(path: hotCache))
        XCTAssertEqual(vm.findingsToClean(for: .selected)?.map(\.path), [cache])
    }
}
