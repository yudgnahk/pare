import XCTest
import PareCore
@testable import PareApp

/// Which rows and groups are open lives with the task: a tab switch keeps it, the end of the task drops it.
@MainActor
final class UninstallOpenRowsTests: XCTestCase {
    private typealias Kit = UninstallTestKit

    private func appKey(_ name: String) -> String { UninstallOpenKey.app(Kit.app(name).id) }
    private func groupKey(_ name: String) -> String { UninstallOpenKey.group("Settings and data", app: Kit.app(name).id) }

    func testOneAppStartsOpenedAndSeveralStartClosed() async throws {
        let one = Kit.model(apps: ["Tidepool"])
        let several = Kit.model(apps: ["Tidepool", "Lumen"])
        try await Kit.openReview(one)
        try await Kit.openReview(several)

        XCTAssertEqual(one.uninstallOpenKeys, [appKey("Tidepool")])
        XCTAssertEqual(several.uninstallOpenKeys, [])
    }

    func testKeysOfTwoAppsAndOfReviewAndResultNeverMeet() {
        let keys = [
            appKey("Tidepool"), appKey("Lumen"), groupKey("Tidepool"), groupKey("Lumen"),
            UninstallOpenKey.kept("Settings and data", app: Kit.app("Tidepool").id),
        ]
        XCTAssertEqual(Set(keys).count, keys.count)
    }

    func testWhatIsOpenSurvivesComingBackToTheTab() async throws {
        let model = Kit.model(apps: ["Tidepool", "Lumen"])
        try await Kit.openReview(model)
        model.toggleOpen(appKey("Lumen"))
        model.toggleOpen(groupKey("Lumen"))

        // What the shell runs when the user returns to Apps.
        model.refreshReview()
        try await Kit.waitUntil { model.canConfirmUninstall }

        XCTAssertEqual(model.uninstallOpenKeys, [appKey("Lumen"), groupKey("Lumen")])
        XCTAssertTrue(model.isOpen(groupKey("Lumen")))
        XCTAssertFalse(model.isOpen(groupKey("Tidepool")))
    }

    func testARowWithNothingToShowHasNothingToOpen() {
        let app = Kit.app("Tidepool")
        let unchecked = UninstallBatch(apps: [app])
        let checked = unchecked.receiving([], forApp: app.id, batchID: unchecked.id)
        let gone = UninstallBatch(apps: [app]).updatingBundleStates { _ in .gone }
        let goneEmpty = gone.receiving([], forApp: app.id, batchID: gone.id)
        let goneWithFiles = gone.receiving(Kit.leftovers(of: app), forApp: app.id, batchID: gone.id)

        XCTAssertFalse(unchecked.items[0].hasFilesToShow, "still checking")
        XCTAssertTrue(checked.items[0].hasFilesToShow, "the app itself")
        XCTAssertFalse(goneEmpty.items[0].hasFilesToShow)
        XCTAssertTrue(goneWithFiles.items[0].hasFilesToShow)
    }

    func testTogglingTwiceClosesAgain() async throws {
        let model = Kit.model(apps: ["Tidepool"])
        try await Kit.openReview(model)

        model.toggleOpen(appKey("Tidepool"))
        XCTAssertFalse(model.isOpen(appKey("Tidepool")))
        model.toggleOpen(appKey("Tidepool"))
        XCTAssertTrue(model.isOpen(appKey("Tidepool")))
    }

    func testOpenRowsLastThroughTheRunAndAreDroppedWithTheTask() async throws {
        let model = Kit.model(apps: ["Tidepool", "Lumen"])
        try await Kit.openReview(model)
        model.toggleOpen(appKey("Lumen"))

        model.confirmUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }
        XCTAssertEqual(model.uninstallOpenKeys, [appKey("Lumen")])

        model.leaveTask()
        XCTAssertEqual(model.uninstallOpenKeys, [])
    }

    func testANewTaskDoesNotInheritWhatWasOpen() async throws {
        let model = Kit.model(apps: ["Tidepool", "Lumen"])
        try await Kit.openReview(model)
        model.toggleOpen(appKey("Tidepool"))
        model.toggleOpen(groupKey("Tidepool"))

        // Opening again without Cancel replaces the Review.
        try await Kit.openReview(model)

        XCTAssertEqual(model.uninstallOpenKeys, [])
    }

    func testTheResultOfOneAppIsOpenedEvenWhenTheUserClosedItsReview() async throws {
        let model = Kit.model(apps: ["Tidepool"])
        try await Kit.openReview(model)
        model.toggleOpen(appKey("Tidepool"))
        XCTAssertEqual(model.uninstallOpenKeys, [])

        model.confirmUninstall()
        try await Kit.waitUntil { model.uninstallState == .finished }

        XCTAssertEqual(model.uninstallOpenKeys, [appKey("Tidepool")])
        // The support folder stayed under "Keep data", so the row has something to show.
        XCTAssertEqual(model.uninstallOutcomes.first?.kept.map(\.path), [Kit.supportPath("Tidepool")])
    }
}
