import XCTest
import PareCore
@testable import PareApp

/// The Review is made from the view model exactly as a confirm would send the selection, and looks again through it.
@MainActor
final class CleanReviewFreezeTests: XCTestCase {

    private static let home = "/nonexistent/pare-freeze/home"
    private let shopRoot = home + "/Code/shop"
    private let blogRoot = home + "/Code/blog"
    private let shopNext = home + "/Code/shop/.next"
    private let shopModules = home + "/Code/shop/node_modules"
    private let blogTarget = home + "/Code/blog/target"
    private let npm = home + "/.npm/_cacache/a"

    private var findings: [ScanFinding] {
        [
            finding(.projectArtifacts, .safe, shopNext, 300),
            finding(.projectArtifacts, .review, shopModules, 500),
            finding(.projectArtifacts, .safe, blogTarget, 200),
            finding(.developerPackageCaches, .safe, npm, 100),
        ]
    }

    private func finding(_ category: ScanCategory, _ risk: RiskLevel, _ path: String, _ bytes: Int64) -> ScanFinding {
        ScanFinding(
            category: category, riskLevel: risk, reason: "test", path: path, sizeBytes: bytes, lastUsed: nil,
            confidence: 0.9
        )
    }

    private var report: ScanReport {
        let summaries = Dictionary(grouping: findings, by: \.category).map { category, items in
            ScanCategorySummary(
                category: category, reclaimableBytes: items.reduce(0) { $0 + $1.sizeBytes }, fileCount: items.count
            )
        }
        return ScanReport(findings: findings, summaries: summaries)
    }

    private var inputs: OwnerInputs {
        OwnerInputs(
            homeDirectory: URL(fileURLWithPath: Self.home),
            installedApps: .empty,
            registeredRoots: [URL(fileURLWithPath: Self.home + "/Code")],
            probe: SnapshotFixtures.FixtureProjectProbe(gitRoots: [shopRoot, blogRoot], markerRoots: [])
        )
    }

    private let hotCache = CacheActivityLabel(activity: .hot, newestEntryDate: Date())

    /// The shop was edited an hour ago, so its builds are held; the blog is idle.
    private func makeModel() -> ScanDashboardViewModel {
        let vm = ScanDashboardViewModel(
            growthStore: GrowthSnapshotStore(
                directory: FileManager.default.temporaryDirectory.appendingPathComponent("pare-freeze-\(UUID().uuidString)")
            ),
            cacheActivityLabeler: { _ in [:] },
            projectActivityLabeler: { _ in [:] }
        )
        vm.applySnapshotResults(report, owners: inputs)
        vm.applyProjectActivity(
            [
                shopRoot: ProjectActivityLabel(newestEditDate: Date().addingTimeInterval(-3_600)),
                blogRoot: ProjectActivityLabel(newestEditDate: Date().addingTimeInterval(-5 * 24 * 3_600)),
            ],
            generation: vm.currentScanGeneration
        )
        return vm
    }

    private func paths(_ review: CleanReview) -> Set<String> { Set(review.findings.map(\.path)) }

    func testTheFrozenFindingsAreExactlyWhatTheSelectionGives() throws {
        let vm = makeModel()
        vm.toggleSelection(path: shopNext)

        let review = try XCTUnwrap(vm.makeCleanReview())

        let selected = vm.selectedFindingsForClean().map(\.path)
        XCTAssertEqual(review.findings.map(\.path).sorted(), selected.sorted())
        XCTAssertEqual(paths(review), [shopNext, blogTarget, npm])
        XCTAssertEqual(review.totals, vm.cleanTotals(for: .selected))
        XCTAssertEqual(review.groups.reduce(0) { $0 + $1.totals.count }, 3)
        XCTAssertEqual(review.groups.reduce(0) { $0 + $1.totals.bytes }, 600)
        XCTAssertEqual(review.holds.projectHeld, [shopNext])
        XCTAssertEqual(review.hotCount, 1)
    }

    func testNoReviewWhileLabelsArePending() {
        let vm = makeModel()
        vm.applySnapshotLabelingCacheActivity()

        XCTAssertNil(vm.makeCleanReview())
    }

    func testALaterTickDoesNotReachTheFrozenReview() throws {
        let vm = makeModel()
        let review = try XCTUnwrap(vm.makeCleanReview())

        vm.toggleSelection(path: shopNext)
        vm.toggleSelection(path: shopModules)

        XCTAssertEqual(paths(review), [blogTarget, npm])
        XCTAssertEqual(paths(review.refreshed(vm.cleanReviewCurrent(for: review))), [blogTarget, npm])
    }

    func testLookingAgainTakesOutWhatTurnedHotAndKeepsWhatWasTickedKnowingly() throws {
        let vm = makeModel()
        vm.toggleSelection(path: shopNext)
        let review = try XCTUnwrap(vm.makeCleanReview())

        vm.applyCacheActivity([npm: hotCache], generation: vm.currentScanGeneration)
        let again = review.refreshed(vm.cleanReviewCurrent(for: review))

        XCTAssertEqual(paths(again), [shopNext, blogTarget])
        XCTAssertEqual(again.leftOut.map(\.finding.path), [npm])
        XCTAssertEqual(again.leftOut.map(\.reason), [.hot])
    }

    func testAnExclusionSinceTheFreezeIsNamedAsOne() throws {
        let vm = makeModel()
        let review = try XCTUnwrap(vm.makeCleanReview())

        vm.applyExclusions(of: [blogTarget])

        let unnamed = vm.cleanReviewCurrent(for: review)
        XCTAssertEqual(unnamed.missing, [blogTarget])
        XCTAssertTrue(unnamed.excluded.isEmpty)

        let named = vm.cleanReviewCurrent(for: review, excludedSince: [blogTarget])
        XCTAssertEqual(named.excluded, [blogTarget])
        XCTAssertTrue(named.missing.isEmpty)

        let again = review.refreshed(named)
        XCTAssertEqual(paths(again), [npm])
        XCTAssertEqual(again.leftOut.map(\.reason), [.excluded])
    }
}
