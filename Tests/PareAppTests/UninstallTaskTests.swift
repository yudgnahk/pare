import Combine
import XCTest
import PareCore
@testable import PareApp

/// Uninstalls nothing: records what it was asked to move, and can hold a run open or refuse an app once.
final class RecordingUninstaller: AppUninstalling, @unchecked Sendable {
    struct Call: Equatable {
        let app: String
        let leftovers: [String]
        let otherCopyPaths: [String]
        let isLeftoverPass: Bool
    }

    private let lock = NSLock()
    private var recorded: [Call] = []
    private var isHeld: Bool
    private var refusesOnce: Set<String>
    private let savesRecords: Bool
    private var saved: [(app: String, id: UUID)] = []

    init(held: Bool = false, refusingOnce names: Set<String> = [], savingRecords: Bool = false) {
        isHeld = held
        refusesOnce = names
        savesRecords = savingRecords
    }

    var calls: [Call] { lock.withLock { recorded } }

    /// One undo record per app that was moved, oldest first.
    var records: [(app: String, id: UUID)] { lock.withLock { saved } }

    func release() { lock.withLock { isHeld = false } }

    func hold() { lock.withLock { isHeld = true } }

    func uninstall(app: InstalledApp, leftovers: [AppLeftover], otherCopyPaths: [String]) async throws -> AppUninstallResult {
        try await answer(app, leftovers, otherCopyPaths, isLeftoverPass: false)
    }

    func cleanLeftovers(
        ofRemoved app: InstalledApp, leftovers: [AppLeftover], otherCopyPaths: [String]
    ) async throws -> AppUninstallResult {
        try await answer(app, leftovers, otherCopyPaths, isLeftoverPass: true)
    }

    private func answer(
        _ app: InstalledApp, _ leftovers: [AppLeftover], _ otherCopyPaths: [String], isLeftoverPass: Bool
    ) async throws -> AppUninstallResult {
        let paths = leftovers.map(\.path)
        lock.withLock {
            recorded.append(Call(app: app.name, leftovers: paths, otherCopyPaths: otherCopyPaths, isLeftoverPass: isLeftoverPass))
        }
        while lock.withLock({ isHeld }) { try await Task.sleep(nanoseconds: 5_000_000) }
        if lock.withLock({ refusesOnce.remove(app.name) != nil }) { throw AppUninstallError.appRunning(app.name) }
        let id: UUID? = savesRecords ? UUID() : nil
        if let id { lock.withLock { saved.append((app.name, id)) } }
        return AppUninstallResult(
            trashed: (isLeftoverPass ? [] : [app.path]) + paths, skipped: [], failed: [], transactionID: id,
            undoSaveError: nil, bundleWasGone: isLeftoverPass
        )
    }
}

struct WillingQuitter: BundleProcessQuitting {
    func canQuit(appAt path: String) -> Bool { true }
    func quit(appAt path: String) async -> BundleQuitResult { .quit }
}

struct NoCaskRecords: CaskRecordCleaning {
    func state(forRemovedApp path: String) async throws -> CaskRecordState { .none }
    func removeRecord(token: String, forRemovedApp path: String) async throws {}
}

enum UninstallTestKit {
    static func app(_ name: String) -> InstalledApp {
        InstalledApp(
            name: name, bundleID: "com.test.\(name.lowercased())", version: "1.0", buildVersion: "100",
            path: "/Applications/\(name).app", sizeBytes: 10, installDate: nil, lastUsed: nil, isMAS: false, isSystemApp: false
        )
    }

    static func cachePath(_ name: String) -> String { "/tmp/pare-test/\(name)/Caches" }
    static func supportPath(_ name: String) -> String { "/tmp/pare-test/\(name)/Support" }

    /// One cache, ticked by "Keep data", and one support folder, not ticked.
    static func leftovers(of app: InstalledApp) -> [AppLeftover] {
        [
            AppLeftover(path: cachePath(app.name), sizeBytes: 1, category: .caches),
            AppLeftover(path: supportPath(app.name), sizeBytes: 2, category: .support),
        ]
    }

    @MainActor
    static func model(
        apps names: [String], uninstaller: RecordingUninstaller = RecordingUninstaller(),
        bundleState: AppBundleState = .movable, homebrewIsBusy: Bool = false,
        onLeftoverCheck: @escaping @Sendable () -> Void = {}
    ) -> AppManagerViewModel {
        let model = AppManagerViewModel(
            leftoverFinder: { app, _, _ in
                onLeftoverCheck()
                return leftovers(of: app)
            },
            batchRunner: UninstallBatchRunner(uninstaller: uninstaller),
            bundleState: { _ in bundleState },
            processQuitter: WillingQuitter(),
            caskRecords: NoCaskRecords(),
            homebrewIsBusy: { homebrewIsBusy }
        )
        model.apps = names.map(app)
        return model
    }

    @MainActor
    static func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    /// Opens the Review for every listed app and waits for its leftover checks.
    @MainActor
    static func openReview(_ model: AppManagerViewModel) async throws {
        model.apps.forEach { model.setApp($0, selected: true) }
        model.requestUninstallSelected()
        try await waitUntil { model.canConfirmUninstall }
    }
}

/// Counts from any thread.
final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int { lock.withLock { count } }
    func add() { lock.withLock { count += 1 } }
}

@MainActor
final class UninstallTaskTests: XCTestCase {
    private typealias Kit = UninstallTestKit

    private func checkedBatch(_ names: [String], state: AppBundleState = .movable) -> UninstallBatch {
        let empty = UninstallBatch(apps: names.map(Kit.app)).updatingBundleStates { _ in state }
        return empty.items.reduce(empty) { $0.receiving(Kit.leftovers(of: $1.app), forApp: $1.id, batchID: empty.id) }
    }

    private func removed(_ name: String) -> AppUninstallOutcome {
        let app = Kit.app(name)
        return AppUninstallOutcome(app: app, status: .finished(AppUninstallResult(
            trashed: [app.path], skipped: [], failed: [], transactionID: nil, undoSaveError: nil
        )))
    }

    private func refused(_ name: String) -> AppUninstallOutcome {
        let error = AppUninstallError.appRunning(name)
        return AppUninstallOutcome(app: Kit.app(name), status: .refused(error.localizedDescription), refusal: error)
    }

    // MARK: - Status of every state

    func testNoBatchOrIdleMeansNoTask() {
        XCTAssertNil(UninstallTaskText.status(batch: nil, state: .confirming, outcomes: []))
        XCTAssertNil(UninstallTaskText.status(batch: checkedBatch(["Tidepool"]), state: .idle, outcomes: []))
    }

    func testConfirmingIsAReviewInApps() {
        let status = UninstallTaskText.status(batch: checkedBatch(["Tidepool"]), state: .confirming, outcomes: [])
        XCTAssertEqual(status, TaskStatus(destination: .apps, kind: .uninstall, phase: .review, label: "Uninstall Tidepool?"))
    }

    func testUninstallingOneAppIsProgressWithoutAFraction() {
        let status = UninstallTaskText.status(batch: checkedBatch(["Tidepool"]), state: .uninstalling, outcomes: [])
        XCTAssertEqual(status, TaskStatus(destination: .apps, kind: .uninstall, phase: .progress, label: "Uninstalling Tidepool"))
    }

    func testUninstallingSeveralAppsCountsTheCurrentOne() {
        let batch = checkedBatch(["Tidepool", "Lumen", "Driftwood"])
        func status(_ outcomes: [AppUninstallOutcome]) -> TaskStatus? {
            UninstallTaskText.status(batch: batch, state: .uninstalling, outcomes: outcomes)
        }
        XCTAssertEqual(status([])?.label, "Uninstalling 1 of 3")
        XCTAssertEqual(status([])?.fraction, 0)
        XCTAssertEqual(status([removed("Tidepool")])?.label, "Uninstalling 2 of 3")
        XCTAssertEqual(status([removed("Tidepool")])?.fraction ?? 0, 1.0 / 3, accuracy: 0.001)
        let all = [removed("Tidepool"), removed("Lumen"), removed("Driftwood")]
        XCTAssertEqual(status(all), status(Array(all.prefix(2))), "The last app stays current until the run ends")
    }

    func testALeftoverPassIsProgressToo() {
        let batch = checkedBatch(["Tidepool"], state: .gone)
        let status = UninstallTaskText.status(batch: batch, state: .uninstalling, outcomes: [])
        XCTAssertEqual(status?.phase, .progress)
        XCTAssertEqual(status?.label, "Cleaning leftovers of Tidepool")
    }

    func testFinishedIsAResultThatSaysWhetherSomethingStayed() {
        let one = checkedBatch(["Tidepool"])
        let clean = UninstallTaskText.status(batch: one, state: .finished, outcomes: [removed("Tidepool")])
        XCTAssertEqual(clean, TaskStatus(destination: .apps, kind: .uninstall, phase: .result, label: "Tidepool uninstalled"))

        let kept = UninstallTaskText.status(batch: one, state: .finished, outcomes: [refused("Tidepool")])
        XCTAssertEqual(kept?.label, "Tidepool not uninstalled")
        XCTAssertEqual(kept?.hasProblems, true)

        let two = checkedBatch(["Tidepool", "Lumen"])
        let mixed = UninstallTaskText.status(batch: two, state: .finished, outcomes: [removed("Tidepool"), refused("Lumen")])
        XCTAssertEqual(mixed?.label, "1 of 2 uninstalled")
        XCTAssertEqual(mixed?.hasProblems, true)
    }

    func testHeaderFactsKeepTheWordsOfTheSheet() {
        let batch = checkedBatch(["Tidepool"])
        let unchecked = UninstallBatch(apps: [Kit.app("Tidepool")])
        XCTAssertEqual(UninstallTaskText.facts(batch: unchecked, state: .confirming, outcomes: []), "Checking leftovers…")
        let ready = UninstallTaskText.facts(batch: batch, state: .confirming, outcomes: [])
        XCTAssertTrue(ready.hasSuffix(" to Trash · Undo in History"), ready)
        XCTAssertEqual(UninstallTaskText.facts(batch: batch, state: .uninstalling, outcomes: []), "Moving to Trash…")
        XCTAssertEqual(UninstallTaskText.facts(batch: batch, state: .finished, outcomes: [removed("Tidepool")]), "Undo in History")
        XCTAssertEqual(UninstallTaskText.facts(batch: batch, state: .finished, outcomes: [refused("Tidepool")]), "Nothing was removed")
    }

    // MARK: - The published status

    func testOneUninstallPublishesEachPhaseOnceAndEndsInTheResult() async throws {
        let model = Kit.model(apps: ["Tidepool"])
        var statuses: [TaskStatus?] = []
        let watch = model.taskStatus.sink { statuses.append($0) }
        defer { watch.cancel() }

        try await Kit.openReview(model)
        model.confirmUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(model.uninstallState, .finished, "A clean single uninstall no longer closes by itself")
        XCTAssertNotNil(model.uninstallBatch)
        XCTAssertEqual(statuses.map { $0?.phase }, [nil, .review, .progress, .result])
        XCTAssertEqual(statuses.last??.hasProblems, false)

        model.leaveTask()
        XCTAssertEqual(statuses.map { $0?.phase }, [nil, .review, .progress, .result, nil])
        XCTAssertNil(model.uninstallBatch)
    }

    func testTryAgainGoesFromResultToReviewWithoutClosingTheTask() async throws {
        let model = Kit.model(apps: ["Tidepool"], uninstaller: RecordingUninstaller(refusingOnce: ["Tidepool"]))
        try await Kit.openReview(model)
        model.confirmUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }
        var phases: [TaskPhase?] = []
        let watch = model.taskStatus.sink { phases.append($0?.phase) }
        defer { watch.cancel() }

        model.retryRefusedApps()

        XCTAssertEqual(phases, [.result, .review])
    }

    func testLeavingIsIgnoredWhileFilesMove() async throws {
        let uninstaller = RecordingUninstaller(held: true)
        let checks = CallCounter()
        let model = Kit.model(apps: ["Tidepool"], uninstaller: uninstaller, onLeftoverCheck: { checks.add() })
        var latest: TaskStatus?
        let watch = model.taskStatus.sink { latest = $0 }
        defer { watch.cancel() }
        try await Kit.openReview(model)
        model.confirmUninstall()
        try await Kit.waitUntil { !uninstaller.calls.isEmpty }

        model.leaveTask()
        model.refreshReview()

        XCTAssertEqual(model.uninstallState, .uninstalling)
        XCTAssertEqual(latest?.phase, .progress)
        XCTAssertEqual(checks.value, 1, "A run must not start a new leftover check")
        uninstaller.release()
        try await Kit.waitUntil { model.uninstallState == .finished }
    }

    func testQuitAndContinueIsProgressAndRunsTheSameRequest() async throws {
        let uninstaller = RecordingUninstaller(refusingOnce: ["Tidepool"])
        let model = Kit.model(apps: ["Tidepool"], uninstaller: uninstaller)
        let app = model.apps[0]
        var latest: TaskStatus?
        let watch = model.taskStatus.sink { latest = $0 }
        defer { watch.cancel() }
        try await Kit.openReview(model)
        model.confirmUninstall()
        try await Kit.waitUntil { model.quittableAppIDs.contains(app.id) }
        XCTAssertEqual(latest?.phase, .result)

        model.quitAndContinue(app)

        XCTAssertEqual(latest?.phase, .progress)
        try await Kit.waitUntil { model.uninstallState == .finished }
        XCTAssertEqual(latest?.label, "Tidepool uninstalled")
        XCTAssertEqual(uninstaller.calls.count, 2)
        XCTAssertEqual(uninstaller.calls.first, uninstaller.calls.last)
    }

    // MARK: - What reaches the uninstaller

    func testOnlyTickedLeftoversAreSent() async throws {
        let uninstaller = RecordingUninstaller()
        let model = Kit.model(apps: ["Tidepool", "Lumen"], uninstaller: uninstaller)
        try await Kit.openReview(model)
        let lumen = try XCTUnwrap(model.uninstallBatch?.items.last)
        model.setChoice(.removeFoundData, for: lumen)

        model.confirmUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }

        XCTAssertEqual(uninstaller.calls, [
            .init(app: "Tidepool", leftovers: [Kit.cachePath("Tidepool")], otherCopyPaths: [], isLeftoverPass: false),
            .init(
                app: "Lumen", leftovers: [Kit.cachePath("Lumen"), Kit.supportPath("Lumen")], otherCopyPaths: [],
                isLeftoverPass: false
            ),
        ])
    }

    func testComingBackChecksAgainAndKeepsTicksMadeByHand() async throws {
        let uninstaller = RecordingUninstaller()
        let checks = CallCounter()
        let model = Kit.model(apps: ["Tidepool"], uninstaller: uninstaller, onLeftoverCheck: { checks.add() })
        try await Kit.openReview(model)
        let item = try XCTUnwrap(model.uninstallBatch?.items.first)
        let support = try XCTUnwrap(item.leftovers?.first { $0.category == .support })
        model.setLeftover(support, ticked: true, for: item)

        model.refreshReview()

        XCTAssertFalse(model.canConfirmUninstall, "Uninstall waits for the new check")
        try await Kit.waitUntil { model.canConfirmUninstall }
        XCTAssertEqual(checks.value, 2)
        XCTAssertEqual(model.uninstallBatch?.items.first?.choiceTitle, "Custom")
        model.confirmUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }
        XCTAssertEqual(uninstaller.calls.map(\.leftovers), [[Kit.cachePath("Tidepool"), Kit.supportPath("Tidepool")]])
    }

    func testAnAppThatIsGoneGetsOnlyALeftoverPass() async throws {
        let uninstaller = RecordingUninstaller()
        let model = Kit.model(apps: ["Tidepool"], uninstaller: uninstaller, bundleState: .gone)
        try await Kit.openReview(model)

        model.confirmUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }

        XCTAssertEqual(uninstaller.calls, [
            .init(app: "Tidepool", leftovers: [Kit.cachePath("Tidepool")], otherCopyPaths: [], isLeftoverPass: true),
        ])
    }
}
