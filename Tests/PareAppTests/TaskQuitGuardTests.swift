import Combine
import XCTest
@testable import PareApp

@MainActor
final class TaskQuitGuardTests: XCTestCase {

    private func makeCenter(with status: TaskStatus?) -> (TaskCenter, SnapshotTaskFlow?) {
        let center = TaskCenter()
        guard let status else { return (center, nil) }
        let flow = SnapshotTaskFlow(status: status)
        center.attach(flow)
        return (center, flow)
    }

    private func uninstall(_ phase: TaskPhase) -> TaskStatus {
        TaskStatus(destination: .apps, kind: .uninstall, phase: phase, label: "Uninstalling 2 of 5")
    }

    func testQuitIsRefusedWhileAnUninstallMovesFiles() {
        let (center, flow) = makeCenter(with: uninstall(.progress))
        var shown: [AppDestination] = []
        let watch = center.revealRequests.sink { shown.append($0) }
        defer { watch.cancel() }

        XCTAssertTrue(TaskQuitGuard(tasks: center).refusesQuit())

        XCTAssertEqual(shown, [.apps])
        XCTAssertEqual(center.notice?.text, "Pare is still uninstalling. Quit again when it is done.")
        XCTAssertEqual(center.notice?.isError, false)
        XCTAssertEqual(center.running, uninstall(.progress), "The run goes on")
        withExtendedLifetime(flow) {}
    }

    func testATaskMaySayItsOwnWordsForTheRefusal() {
        var undoing = uninstall(.progress)
        undoing.quitNotice = "Pare is still putting items back. Quit again when it is done."
        let (center, flow) = makeCenter(with: undoing)

        XCTAssertTrue(TaskQuitGuard(tasks: center).refusesQuit())

        XCTAssertEqual(center.notice?.text, "Pare is still putting items back. Quit again when it is done.")
        withExtendedLifetime(flow) {}
    }

    func testTheNoticeLeavesWhenTheUninstallEnds() {
        let (center, flow) = makeCenter(with: uninstall(.progress))
        XCTAssertTrue(TaskQuitGuard(tasks: center).refusesQuit())
        XCTAssertNotNil(center.notice)

        flow?.leaveTask()

        XCTAssertNil(center.running)
        XCTAssertNil(center.notice, "Nothing is uninstalling any more")
    }

    func testAnotherNoticeStaysWhenATaskEnds() {
        let (center, flow) = makeCenter(with: uninstall(.progress))
        center.show(ShellNotice(id: UUID(), text: "Could not open the folder."))

        flow?.leaveTask()

        XCTAssertEqual(center.notice?.text, "Could not open the folder.")
    }

    func testQuitGoesOnWithoutATaskInProgress() {
        for status in [nil, uninstall(.review), uninstall(.result)] {
            let (center, flow) = makeCenter(with: status)

            XCTAssertFalse(TaskQuitGuard(tasks: center).refusesQuit())

            XCTAssertNil(center.notice)
            withExtendedLifetime(flow) {}
        }
    }

    func testARunningUninstallOfTheRealFlowIsSeen() {
        let store = SnapshotFixtures.makeModelStore()
        XCTAssertFalse(TaskQuitGuard(tasks: store.tasks).refusesQuit())

        store.apps.applySnapshotUninstall(
            apps: SnapshotFixtures.uninstallApps, selected: [], batch: SnapshotFixtures.uninstallBatch, isRunning: true
        )

        XCTAssertTrue(TaskQuitGuard(tasks: store.tasks).refusesQuit())
    }
}
