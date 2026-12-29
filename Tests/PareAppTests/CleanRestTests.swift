import Combine
import XCTest
import PareCore
@testable import PareApp

/// Clean the Rest: a second Review of what a clean kept because it was in use, built only from a newer scan.
@MainActor
final class CleanRestTests: XCTestCase {

    private var fx: CleanTaskFixture!
    private let openFiles = OpenFilesStub()

    override func setUp() async throws {
        fx = try CleanTaskFixture(name: "CleanRestTests")
    }

    override func tearDown() async throws {
        fx.hermetic.remove()
    }

    private func makeModels(_ names: [String]) throws -> CleanTaskFixture.Models {
        try fx.makeModels(names, engine: fx.hermetic.makeEngine(openFiles: openFiles))
    }

    /// A clean that keeps `held` because a process has them open.
    private func cleanKeeping(_ held: [URL], in models: CleanTaskFixture.Models) async throws -> CleanTaskResult {
        openFiles.hold(held)
        await runClean(models)
        return try XCTUnwrap(models.flow.result)
    }

    /// The rescan after a clean, as its results and then its labels land.
    private func landScan(
        _ findings: [ScanFinding], in models: CleanTaskFixture.Models, hot: [URL] = []
    ) {
        models.scan.applySnapshotResults(fx.report(findings))
        let labels = Dictionary(
            hot.map { ($0.path, CacheActivityLabel(activity: .hot, newestEntryDate: Date())) },
            uniquingKeysWith: { first, _ in first }
        )
        models.scan.applyCacheActivity(labels, generation: models.scan.currentScanGeneration)
    }

    private func ticks(_ models: CleanTaskFixture.Models) -> [String] {
        models.scan.selectedFindingsForClean().map(\.path).sorted()
    }

    // MARK: - What a Result keeps

    func testTheResultKeepsEveryPathInUseBeyondTheTwentyItShows() async throws {
        let models = try makeModels((1...22).map { "kept\($0)" } + ["free"])
        let held = Array(models.files.prefix(22))

        let result = try await cleanKeeping(held, in: models)

        XCTAssertEqual(result.kept.map(\.path).sorted(), fx.sorted(held))
        XCTAssertEqual(Set(result.kept.map(\.risk)), [.safe])
        XCTAssertEqual(try fx.cleanedPaths(), [models.files[22].path])
        let shown = CleanTaskText.resultKept(result).reduce(0) { $0 + $1.items.count }
        XCTAssertEqual(shown, CleanupSkipGroup.itemLimit, "The screen lists twenty")
    }

    func testAnItemKeptForAnotherReasonOffersNothing() async throws {
        let models = try makeModels(["one", "two"])
        XCTAssertTrue(models.flow.open())
        try FileManager.default.removeItem(at: models.files[0])

        models.flow.start()
        await waitForCleanupToFinish(models.cleanup)

        let result = try XCTUnwrap(models.flow.result)
        XCTAssertEqual(models.cleanup.lastResult?.skipped.map(\.path), [models.files[0].path])
        XCTAssertTrue(result.kept.isEmpty)
        landScan([fx.finding(models.files[0])], in: models)
        XCTAssertNil(models.flow.restOffer)
        models.flow.openRest()
        XCTAssertEqual(models.flow.phase, .result)
    }

    /// Out of time is worth a second try; a refusal and a project in use are not.
    func testAFolderNobodyCouldCheckIsTriedAgainAndARefusedOneIsNot() {
        let refused = fx.finding(URL(fileURLWithPath: "/nonexistent/pare-rest/shop/node_modules"), risk: .review)
        let edited = fx.finding(URL(fileURLWithPath: "/nonexistent/pare-rest/docs/node_modules"), risk: .review)
        let unchecked = fx.finding(URL(fileURLWithPath: "/nonexistent/pare-rest/blog/node_modules"), risk: .review)

        let kept = CleanTaskResult.kept(
            in: [
                CleanupSkippedItem(path: refused.path, error: .unsafePath(refused.path)),
                CleanupSkippedItem(path: edited.path, error: .projectActive(edited.path)),
                CleanupSkippedItem(path: unchecked.path, error: .projectActivityUnknown(unchecked.path)),
            ],
            risks: [refused.path: .review, edited.path: .review, unchecked.path: .review]
        )

        XCTAssertEqual(kept, [CleanReview.Kept(path: unchecked.path, risk: .review)])
        let found = [unchecked.path: unchecked]
        XCTAssertEqual(CleanReview.rest(of: kept, in: found, reportOnly: .none, holds: .none).findings.map(\.path), [unchecked.path])
        let stillUnknown = CleanReview.rest(
            of: kept, in: found, reportOnly: .none, holds: .init(projectHeld: [unchecked.path], projectUnchecked: [unchecked.path])
        )
        XCTAssertTrue(stillUnknown.isEmpty, "the new scan could not check it either")
        XCTAssertEqual(stillUnknown.leftOut.map(\.reason), [.projectUnchecked])
    }

    // MARK: - Waiting for the new scan

    func testNothingOpensOnRowsFromBeforeTheClean() async throws {
        let models = try makeModels(["one", "two"])
        _ = try await cleanKeeping([models.files[0]], in: models)

        // The results on the page are the ones the clean was made from.
        XCTAssertEqual(models.scan.state, .success)
        XCTAssertNotNil(models.scan.findingsByPath[models.files[0].path])
        XCTAssertEqual(models.flow.restOffer, .scanAgain)
        models.flow.openRest()
        XCTAssertEqual(models.flow.phase, .result)

        models.scan.applySnapshotCleaned()
        models.scan.applySnapshotScanning(step: 1, completed: 1, total: 36, title: "Scanning")
        XCTAssertEqual(models.flow.restOffer, .waiting("Scanning"))
        models.flow.openRest()
        XCTAssertEqual(models.flow.phase, .result)

        models.scan.applySnapshotResults(fx.report([fx.finding(models.files[0])]))
        models.scan.applySnapshotLabelingCacheActivity()
        XCTAssertEqual(models.flow.restOffer, .waiting("Checking recent cache activity"))
        models.flow.openRest()
        XCTAssertEqual(models.flow.phase, .result)

        models.scan.applyCacheActivity([:], generation: models.scan.currentScanGeneration)
        XCTAssertEqual(models.flow.restOffer, .ready)
        XCTAssertEqual(models.cleanup.cleanSerial, 1)
    }

    func testACancelledRescanAsksForANewScan() async throws {
        let models = try makeModels(["one", "two"])
        _ = try await cleanKeeping([models.files[0]], in: models)
        models.scan.applySnapshotCleaned()
        models.scan.applySnapshotScanning(step: 1, completed: 1, total: 36, title: "Scanning")

        models.scan.cancelScan()

        XCTAssertEqual(models.scan.state, .idle, "Rows from before a clean are not shown again")
        XCTAssertEqual(models.flow.restOffer, .scanAgain)
        models.flow.openRest()
        XCTAssertEqual(models.flow.phase, .result)
        XCTAssertNotNil(models.flow.result)
    }

    func testTheFooterIsToldWhenTheScanLands() async throws {
        let models = try makeModels(["one", "two"])
        _ = try await cleanKeeping([models.files[0]], in: models)
        var changes = 0
        let watch = models.flow.objectWillChange.sink { _ in changes += 1 }

        landScan([fx.finding(models.files[0])], in: models)

        XCTAssertGreaterThan(changes, 0)
        watch.cancel()
    }

    // MARK: - The Review it opens

    func testItOpensAReviewOfTheKeptPathsAndCleansNothing() async throws {
        let models = try makeModels(["one", "two", "three", "four"])
        models.scan.toggleSelection(path: models.files[3].path)
        let held = Array(models.files.prefix(2))
        let first = try await cleanKeeping(held, in: models)
        XCTAssertTrue(first.canUndo)
        let log = TaskStatusLog(models.flow)
        // The new scan still lists the kept files and the one the user had unticked.
        landScan([models.files[0], models.files[1], models.files[3]].map { fx.finding($0) }, in: models)
        models.scan.toggleSelection(path: models.files[0].path)
        let ticksBefore = ticks(models)

        models.flow.openRest()

        let review = try XCTUnwrap(models.flow.review)
        XCTAssertTrue(review.isRest)
        XCTAssertEqual(fx.sorted(review), fx.sorted(held), "Whatever is ticked on the page")
        XCTAssertTrue(review.leftOut.isEmpty)
        XCTAssertEqual(ticks(models), ticksBefore, "The page's ticks are not changed")
        XCTAssertEqual(models.cleanup.cleanSerial, 1, "Opening cleans nothing")
        XCTAssertTrue(fx.allExist(held))
        XCTAssertEqual(models.cleanup.state, .idle, "The first Result is closed")
        XCTAssertNil(models.flow.ownedSerial, "Its Undo is History's now")
        XCTAssertEqual(log.all.last??.label, "Clean the Rest")
        XCTAssertEqual(log.phases, [.result, .review])

        openFiles.hold([])
        models.flow.start()
        await waitForCleanupToFinish(models.cleanup)

        XCTAssertEqual(models.cleanup.cleanSerial, 2)
        XCTAssertEqual(try fx.cleanedPaths(), fx.sorted(Array(models.files.prefix(3))))
        XCTAssertTrue(fx.exists(models.files[3]), "Never ticked, never kept")
        XCTAssertEqual(try fx.hermetic.store.loadAll().count, 2, "History keeps both cleans")
        XCTAssertEqual(ticks(models), ticksBefore)
    }

    func testHotAndOnlyCopyPathsAreLeftOutAndNamed() async throws {
        let models = try makeModels(["one", "two", "three", "four", "five"])
        let held = Array(models.files.prefix(4))
        _ = try await cleanKeeping(held, in: models)
        landScan(
            [
                fx.finding(held[0]),
                fx.finding(held[1]),
                fx.finding(held[2], risk: .review, annotations: [.onlyDeviceBackup]),
                fx.finding(held[3], risk: .advanced),
            ],
            in: models, hot: [held[1]]
        )

        models.flow.openRest()

        let review = try XCTUnwrap(models.flow.review)
        XCTAssertEqual(fx.sorted(review), [held[0].path])
        let reasons = Dictionary(
            review.leftOut.map { ($0.finding.path, $0.reason) }, uniquingKeysWith: { first, _ in first }
        )
        XCTAssertEqual(reasons.count, 2)
        XCTAssertEqual(reasons[held[1].path], .hot)
        XCTAssertEqual(reasons[held[2].path], .onlyCopy)
        XCTAssertEqual(Set(CleanTaskText.leftOutLines(review).map(\.text)), [
            "1 item left out: may be your only copy.", "1 item left out: written to recently.",
        ])

        openFiles.hold([])
        models.flow.start()
        await waitForCleanupToFinish(models.cleanup)

        XCTAssertEqual(try fx.cleanedPaths(), [held[0].path, models.files[4].path].sorted())
        XCTAssertTrue(fx.allExist(Array(held.dropFirst())))
    }

    func testARestWithOnlyLeftOutRowsOpensToSayWhyAndAsksNothing() async throws {
        let models = try makeModels(["one", "two"])
        _ = try await cleanKeeping([models.files[0]], in: models)
        landScan([fx.finding(models.files[0])], in: models, hot: [models.files[0]])
        XCTAssertEqual(models.flow.restOffer, .ready)

        models.flow.openRest()

        let review = try XCTUnwrap(models.flow.review)
        XCTAssertTrue(review.isEmpty)
        XCTAssertEqual(review.leftOut.map(\.reason), [.hot])
        models.flow.start()
        XCTAssertEqual(models.cleanup.cleanSerial, 1)
    }

    func testNoOfferWhenTheNewScanListsNoneOfThem() async throws {
        let models = try makeModels(["one", "two"])
        _ = try await cleanKeeping([models.files[0]], in: models)

        landScan([fx.finding(try fx.makeCache("other"))], in: models)

        XCTAssertNil(models.flow.restOffer)
        models.flow.openRest()
        XCTAssertEqual(models.flow.phase, .result)
    }

    // MARK: - Never offered

    func testNoOfferAfterAnUndo() async throws {
        let models = try makeModels(["one", "two"])
        _ = try await cleanKeeping([models.files[0]], in: models)
        landScan([fx.finding(models.files[0])], in: models)
        XCTAssertEqual(models.flow.restOffer, .ready)

        models.flow.undo()
        XCTAssertNil(models.flow.restOffer, "Not during the Undo")
        await waitForUndoToFinish(models.cleanup)

        XCTAssertNil(models.flow.restOffer)
        models.flow.openRest()
        XCTAssertEqual(models.flow.phase, .result)
        XCTAssertNil(models.flow.review)
    }

    func testNoOfferOnceAnotherPagesCleanTookTheCoordinator() async throws {
        let models = try makeModels(["one", "two"])
        _ = try await cleanKeeping([models.files[0]], in: models)
        landScan([fx.finding(models.files[0])], in: models)
        XCTAssertEqual(models.flow.restOffer, .ready)

        _ = try fx.startTrayClean(models.cleanup)

        XCTAssertNil(models.flow.restOffer)
        await waitForCleanupToFinish(models.cleanup)
        landScan([fx.finding(models.files[0])], in: models)
        XCTAssertNil(models.flow.restOffer)
        models.flow.openRest()
        XCTAssertEqual(models.flow.phase, .result)
    }

    func testNoOfferAfterAnEngineError() async throws {
        let engine = CleanupEngine(store: fx.hermetic.store, exclusionsProvider: { nil })
        let models = try fx.makeModels(engine: engine)
        await runClean(models)

        landScan(models.files.map { fx.finding($0) }, in: models)

        XCTAssertNil(models.flow.restOffer)
    }
}
