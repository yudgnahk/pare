import XCTest
import PareCore
@testable import PareApp

@MainActor
final class ScanDashboardViewModelTests: XCTestCase {

    private var hermetic: HermeticCleanupFixture!

    override func setUp() async throws {
        hermetic = try HermeticCleanupFixture(name: "ScanDashboardViewModelTests")
    }

    override func tearDown() async throws {
        hermetic?.remove()
    }

    private func makeCoordinator() -> CleanupCoordinator {
        CleanupCoordinator(engine: hermetic.makeEngine())
    }

    /// Other view models (Disk Analyzer) read scan findings through this snapshot;
    /// it must start empty rather than crash before any scan has run.
    func testLatestFindingsSnapshotStartsEmpty() {
        let vm = ScanDashboardViewModel()
        XCTAssertTrue(vm.latestFindingsSnapshot.isEmpty)
    }

    func testInjectedCleanupCoordinatorIsUsed() {
        let coordinator = makeCoordinator()
        let vm = ScanDashboardViewModel(cleanup: coordinator)
        XCTAssertTrue(vm.cleanup === coordinator)
    }

    /// One coordinator means one busy guard across Smart Scan and the Disk Analyzer.
    func testAppModelStoreSharesOneCleanupCoordinator() {
        let store = AppModelStore()
        XCTAssertTrue(store.scan.cleanup === store.cleanup)
        XCTAssertTrue(store.disk.coordinator === store.cleanup)
    }

    /// The Disk Analyzer's "Run Smart Scan" must not swap the rows under an open Review.
    func testAScanAskedForElsewhereIsRefusedUnderAnOpenReview() {
        let store = AppModelStore()
        let finding = ScanFinding(
            category: .userCaches, riskLevel: .safe, reason: "Test", path: "/nonexistent/pare-store/Library/Caches/one",
            sizeBytes: 4, lastUsed: nil, confidence: 1
        )
        store.scan.applySnapshotResults(ScanReport(
            findings: [finding],
            summaries: [ScanCategorySummary(category: .userCaches, reclaimableBytes: 4, fileCount: 1)]
        ))
        XCTAssertTrue(store.cleanTask.open())

        store.runSmartScanFromOtherPage()

        XCTAssertEqual(store.scan.state, .success, "No scan started")
        XCTAssertEqual(store.tasks.notice?.text, "Finish or cancel the clean to scan again.")
        XCTAssertEqual(store.tasks.notice?.isError, false)
        XCTAssertEqual(store.cleanTask.review?.findings.map(\.path), [finding.path])
        store.cleanTask.leaveTask()
    }

    /// A Disk Analyzer request is never confirmed or cancelled through the Smart Scan flow.
    func testTheCleanFlowLeavesADiskReviewRequestAlone() {
        let coordinator = makeCoordinator()
        let vm = ScanDashboardViewModel(cleanup: coordinator)
        let flow = CleanTaskModel(cleanup: coordinator, scan: vm)
        coordinator.request(.diskReview)

        XCTAssertFalse(flow.open())
        flow.start()
        flow.leaveTask()

        XCTAssertEqual(coordinator.pending, .diskReview)
        XCTAssertEqual(coordinator.state, .confirming)
    }

    func testFinalizeStateCapsProgressAndRelabelsUntilResultsApply() {
        let vm = ScanDashboardViewModel()
        vm.applySnapshotScanning(step: 3, completed: 36, total: 36, title: "Last rule")
        XCTAssertFalse(vm.isFinalizingScan)
        XCTAssertEqual(vm.scanProgress, ScanDashboardViewModel.finalizingProgressCap, accuracy: 0.0001)

        vm.beginFinalizingScan()

        XCTAssertTrue(vm.isFinalizingScan)
        XCTAssertTrue(vm.isScanning)
        XCTAssertEqual(vm.scanStepTitle, "Preparing results…")
        XCTAssertEqual(vm.scanProgress, ScanDashboardViewModel.finalizingProgressCap, accuracy: 0.0001)
        XCTAssertLessThan(vm.scanProgress, 1.0)

        vm.applySnapshotResults(ScanReport(findings: [], summaries: []))

        XCTAssertFalse(vm.isFinalizingScan)
        XCTAssertEqual(vm.state, .success)
    }

    func testProgressNeverExceedsCapBeforeResultsApply() {
        let vm = ScanDashboardViewModel()
        vm.applySnapshotScanning(step: 1, completed: 0, total: 36, title: "First rule")
        var previous = vm.scanProgress
        for completed in 1...36 {
            vm.applyRuleProgress(completed: completed, total: 36, title: "Rule \(completed)")
            XCTAssertGreaterThanOrEqual(vm.scanProgress, previous)
            XCTAssertLessThanOrEqual(vm.scanProgress, ScanDashboardViewModel.finalizingProgressCap)
            previous = vm.scanProgress
        }
        vm.beginFinalizingScan()
        XCTAssertEqual(vm.scanProgress, previous, accuracy: 0.0001)
    }

    func testLateRuleCallbackAfterFinalizeIsIgnored() {
        let vm = ScanDashboardViewModel()
        vm.applySnapshotScanning(step: 3, completed: 35, total: 36, title: "Almost")
        vm.applyRuleProgress(completed: 36, total: 36, title: "Last rule")
        vm.beginFinalizingScan()

        vm.applyRuleProgress(completed: 36, total: 36, title: "Late rule")

        XCTAssertEqual(vm.scanStepTitle, ScanDashboardViewModel.finalizingTitle)
        XCTAssertEqual(vm.scanStep, 3)
        XCTAssertEqual(vm.scanProgress, ScanDashboardViewModel.finalizingProgressCap, accuracy: 0.0001)
    }

    func testCancelClearsFinalizeState() {
        let vm = ScanDashboardViewModel()
        vm.applySnapshotScanning(step: 3, completed: 36, total: 36, title: "Last rule")
        vm.beginFinalizingScan()

        vm.cancelScan()

        XCTAssertFalse(vm.isFinalizingScan)
        XCTAssertEqual(vm.scanProgress, 0)
    }

    func testScanProgressWithoutRulesIsZero() {
        XCTAssertEqual(ScanDashboardViewModel().scanProgress, 0)
    }

    /// The floating action bar must not look clickable while a (re)scan makes its requests no-ops.
    func testCleanupActionsEnabledOnlyAfterSuccessfulScanWhenIdle() {
        let cases: [(name: String, state: ScanDashboardViewModel.ScanState, cleaning: Bool, undoing: Bool, labeling: Bool, expected: Bool)] = [
            ("success", .success, false, false, false, true),
            ("scanning", .scanning, false, false, false, false),
            ("idle", .idle, false, false, false, false),
            ("success while cleaning", .success, true, false, false, false),
            ("success while undoing", .success, false, true, false, false),
            ("success while labeling cache activity", .success, false, false, true, false),
        ]
        for testCase in cases {
            let result = ScanDashboardViewModel.cleanupActionsEnabled(
                state: testCase.state, isCleaning: testCase.cleaning, isUndoing: testCase.undoing,
                isLabelingCacheActivity: testCase.labeling
            )
            XCTAssertEqual(result, testCase.expected, testCase.name)
        }
    }

    func testCanRequestCleanupIsFalseWhileScanning() {
        let vm = ScanDashboardViewModel()
        XCTAssertFalse(vm.canRequestCleanup)

        vm.applySnapshotScanning(step: 1, completed: 0, total: 1, title: "Scanning")

        XCTAssertFalse(vm.canRequestCleanup)
    }

    func testUnreadPlacesWarningNamesThemAndLeavesTheCountOut() {
        let home = URL(fileURLWithPath: "/Users/tester")
        let report = ScanReport(
            findings: [],
            summaries: [],
            unreadableLocations: [
                "/Users/tester/Desktop", "/Users/tester/Library/Application Support/Google/Chrome/Default",
                "/private/var/folders/zz/abc/T/com.apple.example/TemporaryItems",
            ]
        )
        let places = UnreadablePlaces(paths: report.unreadableLocations, home: home)

        XCTAssertEqual(ScanDashboardViewModel.makeScanWarnings(from: report), [])
        XCTAssertEqual(
            ScanDashboardViewModel.unreadPlacesWarning(places, access: .denied, cardShown: false),
            "Couldn't read Chrome and Desktop without Full Disk Access."
        )
        XCTAssertEqual(
            ScanDashboardViewModel.unreadPlacesWarning(places, access: .unknown, cardShown: false),
            "Couldn't read Chrome and Desktop without Full Disk Access."
        )
        XCTAssertEqual(
            ScanDashboardViewModel.unreadPlacesWarning(places, access: .granted, cardShown: false),
            "Couldn't read Chrome and Desktop."
        )
    }

    func testTheCardNamesUnreadPlacesSoTheWarningStaysOut() {
        let places = UnreadablePlaces(names: ["Chrome"], systemTemporaryCount: 0)

        XCTAssertNil(ScanDashboardViewModel.unreadPlacesWarning(places, access: .denied, cardShown: true))
    }

    func testSystemTempFoldersAloneRaiseNoWarning() {
        let places = UnreadablePlaces(
            paths: ["/private/var/folders/zz/abc/T/com.apple.example/TemporaryItems"],
            home: URL(fileURLWithPath: "/Users/tester")
        )

        XCTAssertNil(ScanDashboardViewModel.unreadPlacesWarning(places, access: .denied, cardShown: false))
    }

    func testIncompleteRuleProducesPartialResultsWarning() {
        let report = ScanReport(
            findings: [],
            summaries: [],
            incompleteRules: [ScanIncompleteRule(
                ruleID: "project-artifacts-v2",
                ruleTitle: "Project Local Build Caches",
                message: "Stopped after 60 s, 3 of 9 project folders fully scanned."
            )]
        )

        let warnings = ScanDashboardViewModel.makeScanWarnings(from: report)

        XCTAssertEqual(warnings, [
            "Project Local Build Caches: scan incomplete, results are partial. Stopped after 60 s, 3 of 9 project folders fully scanned."
        ])
    }

    func testExcludingTheOnlyPartialFindingClearsTheCategoryFlag() {
        let partial = ScanFinding(
            category: .userCaches, riskLevel: .safe, reason: "test", path: "/a",
            sizeBytes: 1000, lastUsed: nil, confidence: 1, isSizeComplete: false
        )
        let complete = ScanFinding(
            category: .userCaches, riskLevel: .safe, reason: "test", path: "/b",
            sizeBytes: 1000, lastUsed: nil, confidence: 1
        )
        let current = [SummaryItem(
            summary: ScanCategorySummary(category: .userCaches, reclaimableBytes: 2000, fileCount: 2),
            hasPartialSize: true
        )]

        let kept = ScanDashboardViewModel.summaries(current, removing: [complete], remaining: [partial], folderRows: [:])
        let cleared = ScanDashboardViewModel.summaries(current, removing: [partial], remaining: [complete], folderRows: [:])

        XCTAssertEqual(kept.map(\.hasPartialSize), [true])
        XCTAssertEqual(cleared.map(\.hasPartialSize), [false])
        XCTAssertEqual(cleared.map(\.reclaimableBytes), [1000])
    }
}
