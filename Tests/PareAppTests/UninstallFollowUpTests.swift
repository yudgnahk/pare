import PareCore
import XCTest
@testable import PareApp

/// Quit When Done must not take a Result away while it still asks something of the user.
@MainActor
final class UninstallFollowUpTests: XCTestCase {
    private typealias Kit = UninstallTestKit

    private static let daemon = "/tmp/pare-test/Library/LaunchDaemons/com.test.harbor.plist"
    private let app = Kit.app("Harbor")

    private func batch(hasSystemFiles: Bool) -> UninstallBatch {
        let empty = UninstallBatch(apps: [app]).updatingBundleStates { _ in .movable }
        let system = AppLeftover(
            path: Self.daemon, sizeBytes: 1, category: .launchDaemons, reportOnlyReason: "System file, needs an administrator"
        )
        return empty.receiving(Kit.leftovers(of: app) + (hasSystemFiles ? [system] : []), forApp: app.id, batchID: empty.id)
    }

    private var removed: AppUninstallOutcome {
        AppUninstallOutcome(app: app, status: .finished(AppUninstallResult(
            trashed: [app.path], skipped: [], failed: [], transactionID: nil, undoSaveError: nil
        )))
    }

    private func guide(gone: Set<String> = [], running: Set<String> = []) -> SystemFilesGuide {
        SystemFilesGuide(
            items: [SystemItem(path: Self.daemon, category: .launchDaemons, ownership: .owned, label: nil)],
            gone: gone, running: running
        )
    }

    private func status(
        hasSystemFiles: Bool = false, records: [UninstallRecord] = [], guide: SystemFilesGuide? = nil,
        homebrew: HomebrewRecordStep? = nil
    ) throws -> TaskStatus {
        try XCTUnwrap(UninstallTaskText.status(
            batch: batch(hasSystemFiles: hasSystemFiles), state: .finished, outcomes: [removed], records: records,
            systemGuides: guide.map { [app.id: $0] } ?? [:], homebrew: homebrew.map { [app.id: $0] } ?? [:]
        ))
    }

    func testACleanUninstallNeedsNothing() throws {
        XCTAssertFalse(try status().needsFollowUp)
    }

    func testSystemFilesStayAStepUntilTheyAreGoneAndStopped() throws {
        XCTAssertTrue(try status(hasSystemFiles: true).needsFollowUp, "still being read")
        XCTAssertTrue(try status(hasSystemFiles: true, guide: guide()).needsFollowUp)
        XCTAssertTrue(try status(hasSystemFiles: true, guide: guide(gone: [Self.daemon], running: [Self.daemon])).needsFollowUp)
        XCTAssertFalse(try status(hasSystemFiles: true, guide: guide(gone: [Self.daemon])).needsFollowUp)
    }

    func testHomebrewsRecordIsAStepUntilItIsGone() throws {
        let open: [HomebrewRecordStep] = [.checking, .removable(token: "harbor"), .listed, .removing, .failed("No answer.", token: nil)]
        for step in open {
            XCTAssertTrue(try status(homebrew: step).needsFollowUp, "\(step)")
        }
        XCTAssertFalse(try status(homebrew: .removed).needsFollowUp)
    }

    func testAnAppThatIsBackNeedsNothing() throws {
        let back = UninstallRecord(id: UUID(), appID: app.id, itemCount: 1, undo: RecordUndo(restoredPaths: [app.path]))
        XCTAssertFalse(try status(hasSystemFiles: true, records: [back], guide: guide()).needsFollowUp)
    }

    func testItIsNoProblemForTheSidebar() throws {
        XCTAssertFalse(try status(hasSystemFiles: true, guide: guide()).hasProblems)
    }

    func testAnUndoThatWasNotRecordedIsAProblem() throws {
        let undo = RecordUndo(restoredPaths: [app.path], recordSaveFailed: true)
        let record = UninstallRecord(id: UUID(), appID: app.id, itemCount: 1, undo: undo)
        XCTAssertTrue(try status(records: [record]).hasProblems)
    }

    func testQuitWhenDoneStaysOpenOverAStepForTheUser() async throws {
        let kit = QuitKit(TaskStatus(destination: .apps, kind: .uninstall, phase: .progress, label: "Uninstalling Harbor"))
        _ = kit.guardian.reply()
        kit.pressRisky()

        kit.flow.subject.send(TaskStatus(
            destination: .apps, kind: .uninstall, phase: .result, label: "Harbor uninstalled", needsFollowUp: true
        ))
        try await kit.waitUntil { kit.center.notice != nil }

        XCTAssertEqual(kit.quits, 0)
        XCTAssertEqual(kit.center.notice?.detail, "Read “Harbor uninstalled” first.")
    }
}
