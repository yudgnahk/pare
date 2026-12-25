import AppKit
import XCTest
import PareCore
@testable import PareApp

/// An error stays until the user closed it, whatever is said after it, and it is spoken once.
@MainActor
final class ShellNoticeTests: XCTestCase {
    private let exclusion = ShellNotice.exclusionNotSaved("The disk is full.")
    private let export = ShellNotice.exportFailed("Could not export CSV: The disk is full.")
    private let refusal = ShellNotice(id: UUID(), text: "Finish “Uninstall 2 apps” first.", isError: false)

    func testAnErrorComesBackAfterTheNoticeThatCoveredIt() {
        let center = TaskCenter()
        center.show(exclusion)
        center.show(refusal)
        XCTAssertEqual(center.notice, refusal, "The answer to the last click is on top")

        center.dismissNotice()
        XCTAssertEqual(center.notice, exclusion)

        center.dismissNotice()
        XCTAssertNil(center.notice)
    }

    func testEveryUnreadErrorIsShownNewestFirst() {
        let center = TaskCenter()
        center.show(exclusion)
        center.show(export)
        XCTAssertEqual(center.notice, export)

        center.dismissNotice()
        XCTAssertEqual(center.notice, exclusion)
        center.dismissNotice()
        XCTAssertNil(center.notice)
    }

    func testAnInformationalNoticeIsReplacedForGood() {
        let center = TaskCenter()
        center.show(refusal)
        center.show(export)

        center.dismissNotice()

        XCTAssertNil(center.notice)
    }

    func testTheSameFailureTwiceIsOneNotice() {
        let center = TaskCenter()
        let again = ShellNotice.exclusionNotSaved("The disk is full.")
        center.show(exclusion)
        center.show(again)
        XCTAssertEqual(center.notice, again)

        center.dismissNotice()

        XCTAssertNil(center.notice)
    }

    func testAQuitQuestionLosesNoError() {
        let kit = QuitKit()
        kit.center.show(exclusion)
        kit.center.setOutsideWork(OutsideWork.restoring)
        _ = kit.guardian.reply()
        XCTAssertNotNil(kit.center.quitQuestionWithoutScreen)

        kit.pressSafe()

        XCTAssertNil(kit.center.quitQuestionWithoutScreen)
        XCTAssertEqual(kit.center.notice, exclusion)
    }

    func testANoticeIsSpokenOnceAndOnlyCountsWhenItWasHeard() {
        let center = TaskCenter()
        var spoken: [String] = []

        center.announceOnce(exclusion) { _ in false }
        for _ in 0..<2 {
            center.announceOnce(exclusion) { spoken.append($0); return true }
        }

        XCTAssertEqual(spoken, ["Exclusion not saved. The disk is full."])
        center.announceOnce(export) { spoken.append($0); return true }
        XCTAssertEqual(spoken.count, 2)
    }

    // MARK: - Texts

    func testEveryFailureIsAnErrorWithItsReason() {
        let notices: [(ShellNotice, String)] = [
            (.exclusionNotSaved("Why."), "Exclusion not saved."), (.exportFailed("Why."), "Export failed."),
            (.diagnosticsNotBuilt("Why."), "Could not build diagnostics."),
            (.diagnosticsNotSaved("Why."), "Could not save diagnostics."),
        ]
        for (notice, text) in notices {
            XCTAssertEqual(notice.text, text)
            XCTAssertEqual(notice.detail, "Why.")
            XCTAssertTrue(notice.staysUntilRead, text)
        }
    }

    func testAFailedExclusionReachesTheShell() {
        let store = SnapshotFixtures.makeModelStore()

        store.scan.onExclusionFailed("The disk is full.")

        XCTAssertEqual(store.tasks.notice?.text, "Exclusion not saved.")
        XCTAssertEqual(store.tasks.notice?.detail, "The disk is full.")
    }

    func testTheStrandedAppNoticeSaysEverythingAndOnlyShowsTheCopy() throws {
        let app = URL(fileURLWithPath: "/fake/Tidepool.app")
        var shown: [URL] = []
        let notice = StrandedAppNotice.notice(for: [app]) { shown = $0 }

        XCTAssertEqual(notice.text, "Pare still has a copy of Tidepool.app.")
        XCTAssertEqual(notice.detail, StrandedAppNotice.detail)
        XCTAssertTrue(notice.staysUntilRead)
        let action = try XCTUnwrap(notice.action)
        XCTAssertEqual(action.title, "Show in Finder")
        action.run()
        XCTAssertEqual(shown, [app])
    }

    // MARK: - Above the bars

    func testAScrollingPageGetsRoomForTheNoticeOnlyWhileOneShows() {
        XCTAssertEqual(BottomBarLayout.room(noticeHeight: 0), 0)
        XCTAssertEqual(BottomBarLayout.room(noticeHeight: 56), 56 + AppTheme.Spacing.md)
    }

    func testANoticeRisesAboveTheHighestBar() {
        XCTAssertEqual(BottomBarLayout.lift(barTops: [], height: 640), 0)
        XCTAssertEqual(BottomBarLayout.lift(barTops: [560], height: 640), 80)
        XCTAssertEqual(BottomBarLayout.lift(barTops: [600, 440], height: 640), 200)
        XCTAssertEqual(BottomBarLayout.lift(barTops: [700], height: 640), 0, "A bar still sliding in from below")
    }
}
