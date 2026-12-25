import PareCore
import XCTest
@testable import PareApp

/// Groups that are ticked path by path: which open by themselves, how a long one is cut, what their line says.
@MainActor
final class UninstallPathListsTests: XCTestCase {
    private typealias Kit = UninstallTestKit

    private let app = Kit.app("Tidepool")
    private var uncertainKey: String { UninstallOpenKey.group("Might belong to another app", app: app.id) }
    private var sharedKey: String { UninstallOpenKey.group("Shared with related apps", app: app.id) }

    nonisolated private static func derived(_ count: Int) -> [AppLeftover] {
        (0..<count).map {
            AppLeftover(path: "/tmp/pare-test/Derived-\($0)", sizeBytes: 10, category: .support, isSelectedByDefault: false)
        }
    }

    nonisolated private static let group = AppLeftover(
        path: "/tmp/pare-test/Group-1", sizeBytes: 10, category: .groupContainers, isGroupContainer: true
    )

    private func makeModel(finding leftovers: [AppLeftover]) -> AppManagerViewModel {
        let model = AppManagerViewModel(
            leftoverFinder: { _, _, _ in leftovers },
            batchRunner: UninstallBatchRunner(uninstaller: RecordingUninstaller()),
            bundleState: { _ in .movable },
            processQuitter: WillingQuitter(),
            caskRecords: NoCaskRecords(),
            homebrewIsBusy: { false }
        )
        model.apps = [app]
        return model
    }

    // MARK: - Opening

    func testFewPathsOpenByThemselvesAndManyWait() async throws {
        let few = makeModel(finding: Self.derived(UninstallPathLists.opensUpTo) + [Self.group])
        let many = makeModel(finding: Self.derived(UninstallPathLists.opensUpTo + 1) + [Self.group])
        try await Kit.openReview(few)
        try await Kit.openReview(many)

        XCTAssertTrue(few.isOpen(uncertainKey))
        XCTAssertTrue(few.isOpen(sharedKey))
        XCTAssertFalse(many.isOpen(uncertainKey))
        XCTAssertTrue(many.isOpen(sharedKey))
        XCTAssertEqual(many.uninstallBatch?.items.first?.tickedLeftovers.count, 0, "open is not ticked")
    }

    func testAGroupTheUserClosedStaysClosedAfterANewCheck() async throws {
        let model = makeModel(finding: Self.derived(2))
        try await Kit.openReview(model)
        model.toggleOpen(uncertainKey)

        model.refreshReview()
        try await Kit.waitUntil { model.canConfirmUninstall }

        XCTAssertFalse(model.isOpen(uncertainKey))
    }

    func testTheNextTaskStartsAnew() async throws {
        let model = makeModel(finding: Self.derived(2))
        try await Kit.openReview(model)
        model.toggleOpen(uncertainKey)
        model.showMorePaths(of: uncertainKey)
        model.leaveTask()
        XCTAssertEqual(model.uninstallPathLists, UninstallPathLists())

        try await Kit.openReview(model)

        XCTAssertTrue(model.isOpen(uncertainKey))
        XCTAssertEqual(model.uninstallPathLists.limit(of: uncertainKey), UninstallPathLists.step)
    }

    // MARK: - A long list

    func testACutListNeverHidesATickedPath() {
        let members = Self.derived(250)
        let ticked: Set<String> = [members[1].path, members[240].path]

        let shown = UninstallPathLists.shown(members, limit: 100) { ticked.contains($0.path) }

        XCTAssertEqual(shown.map(\.path), members.prefix(100).map(\.path) + [members[240].path])
        XCTAssertEqual(UninstallPathLists.shown(members, limit: 300) { _ in false }.count, 250)
    }

    func testShowMoreAddsOneStepToItsOwnGroup() {
        let lists = UninstallPathLists().showingMore(of: "a").showingMore(of: "a")

        XCTAssertEqual(lists.limit(of: "a"), 3 * UninstallPathLists.step)
        XCTAssertEqual(lists.limit(of: "b"), UninstallPathLists.step)
    }

    // MARK: - Words

    func testTheLineSaysHowManyAreTickedAndTheirSize() {
        let megabyte: Int64 = 1_000_000
        let format = ScanReportPresenter.formatExactBytes
        XCTAssertEqual(UninstallGroupText.ticked(2, of: 14), "2 of 14 ticked")
        XCTAssertEqual(UninstallGroupText.size(ticked: 0, of: 5 * megabyte), format(5 * megabyte))
        XCTAssertEqual(UninstallGroupText.size(ticked: 5 * megabyte, of: 5 * megabyte), format(5 * megabyte))
        XCTAssertEqual(
            UninstallGroupText.size(ticked: 2 * megabyte, of: 5 * megabyte), "\(format(2 * megabyte)) of \(format(5 * megabyte))"
        )
    }

    func testVoiceOverReadsTheReasonWithThePath() {
        XCTAssertEqual(
            UninstallGroupText.spokenPath(Self.derived(1)[0]),
            "Application Support, /tmp/pare-test/Derived-0, May belong to another app"
        )
    }
}
