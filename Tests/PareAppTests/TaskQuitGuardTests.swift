import AppKit
import Combine
import PareCore
import XCTest
@testable import PareApp

/// Quitting while files move: asked on the task's screen, and never in the middle of a change.
@MainActor
final class TaskQuitGuardTests: XCTestCase {

    private static let moving: [(AppDestination, TaskKind)] = [(.smartScan, .clean), (.disk, .diskReview), (.apps, .uninstall)]

    private func uninstall(_ phase: TaskPhase, hasProblems: Bool = false) -> TaskStatus {
        TaskStatus(
            destination: .apps, kind: .uninstall, phase: phase,
            label: phase == .result ? "2 of 5 uninstalled" : "Uninstalling 2 of 5", hasProblems: hasProblems
        )
    }

    // MARK: - Nothing in the way

    func testQuitIsImmediateWithoutATaskInProgress() {
        for status in [nil, uninstall(.review), uninstall(.result), uninstall(.result, hasProblems: true)] {
            let kit = QuitKit(status)

            XCTAssertEqual(kit.guardian.reply(), .terminateNow)

            XCTAssertNil(kit.center.quitQuestion)
            XCTAssertEqual(kit.windowsShown, 0)
        }
    }

    func testEveryKindOfTaskHasADecision() {
        XCTAssertEqual(TaskKind.allCases.filter(\.movesFiles), [.clean, .diskReview, .uninstall])
    }

    // MARK: - The question

    func testATaskThatMovesFilesIsAskedAboutOnItsOwnScreen() {
        for (destination, kind) in Self.moving {
            let kit = QuitKit(TaskStatus(destination: destination, kind: kind, phase: .progress, label: "Working"))

            XCTAssertEqual(kit.guardian.reply(), .terminateCancel)

            XCTAssertEqual(kit.revealed, [destination])
            XCTAssertEqual(kit.windowsShown, 1)
            let card = kit.center.quitQuestion(in: destination)?.card
            XCTAssertEqual(card?.title, "Pare is still moving files")
            XCTAssertEqual(card?.detail, "Pare can quit when this is done.")
            XCTAssertEqual(card?.safe.title, "Keep Working")
            XCTAssertEqual(card?.risky?.title, "Quit When Done")
            XCTAssertNil(kit.center.quitQuestionWithoutScreen, "One question, on one place")
            XCTAssertEqual(kit.center.markedStatus(for: destination)?.needsAnswer, true)
        }
    }

    func testARunningUninstallOfTheRealFlowIsSeen() {
        let store = SnapshotFixtures.makeModelStore()
        let guardian = TaskQuitGuard(
            tasks: store.tasks, homebrew: HomebrewQuitGuard(activity: HomebrewActivity()), showWindow: {}, quit: {}
        )
        XCTAssertEqual(guardian.reply(), .terminateNow)

        store.apps.applySnapshotUninstall(
            apps: SnapshotFixtures.uninstallApps, selected: [], batch: SnapshotFixtures.uninstallBatch, isRunning: true
        )

        XCTAssertEqual(guardian.reply(), .terminateCancel)
        XCTAssertEqual(store.tasks.quitQuestion(in: .apps)?.step, .movingFiles)
    }

    func testASecondQuitKeepsTheSameQuestion() throws {
        let kit = QuitKit(uninstall(.progress))
        _ = kit.guardian.reply()
        let first = try XCTUnwrap(kit.center.quitQuestion?.id)

        XCTAssertEqual(kit.guardian.reply(), .terminateCancel)

        XCTAssertEqual(kit.center.quitQuestion?.id, first)
        XCTAssertEqual(kit.windowsShown, 2, "It is brought into view again")
        XCTAssertEqual(kit.quits, 0)
    }

    func testKeepWorkingClosesTheQuestionAndQuitsNothing() async throws {
        let kit = QuitKit(uninstall(.progress))
        _ = kit.guardian.reply()

        kit.pressSafe()
        kit.flow.subject.send(uninstall(.result))
        try await kit.settle()

        XCTAssertNil(kit.center.quitQuestion)
        XCTAssertEqual(kit.quits, 0)
    }

    func testAnUnansweredQuestionGoesWithTheTaskAndQuitsNothing() async throws {
        let kit = QuitKit(uninstall(.progress))
        _ = kit.guardian.reply()

        kit.flow.subject.send(uninstall(.result))
        try await kit.waitUntil { kit.center.quitQuestion == nil }

        XCTAssertNil(kit.center.quitQuestion)
        XCTAssertEqual(kit.quits, 0)
        XCTAssertNil(kit.center.notice)
    }

    // MARK: - Quit When Done

    func testQuitWhenDoneQuitsOnceTheResultIsThere() async throws {
        let kit = QuitKit(uninstall(.progress))
        _ = kit.guardian.reply()

        kit.pressRisky()
        XCTAssertEqual(kit.step, .quitsWhenDone)
        var later = uninstall(.progress)
        later.fraction = 0.8
        kit.flow.subject.send(later)
        try await kit.settle()
        XCTAssertEqual(kit.quits, 0, "Progress is not the end")

        kit.flow.subject.send(uninstall(.result))
        XCTAssertEqual(kit.quits, 0, "Not while the flow is still saying so")
        try await kit.waitUntil { kit.quits > 0 }

        XCTAssertEqual(kit.quits, 1)
        XCTAssertEqual(kit.lastReply, .terminateNow)
        XCTAssertNil(kit.center.quitQuestion)
    }

    func testDontQuitTakesQuitWhenDoneBack() async throws {
        let kit = QuitKit(uninstall(.progress))
        _ = kit.guardian.reply()
        kit.pressRisky()
        XCTAssertEqual(kit.center.quitQuestion?.card.safe.title, "Don't Quit")
        XCTAssertNil(kit.center.quitQuestion?.card.risky)

        kit.pressSafe()
        kit.flow.subject.send(uninstall(.result))
        try await kit.settle()

        XCTAssertEqual(kit.quits, 0)
    }

    func testAResultWithProblemsKeepsPareOpen() async throws {
        let kit = QuitKit(uninstall(.progress))
        _ = kit.guardian.reply()
        kit.pressRisky()

        XCTAssertEqual(kit.windowsShown, 1, "for the question")

        kit.flow.subject.send(uninstall(.result, hasProblems: true))
        try await kit.waitUntil { kit.center.notice != nil }

        XCTAssertEqual(kit.quits, 0)
        XCTAssertEqual(kit.windowsShown, 2, "the window may be closed or hidden by now")
        XCTAssertEqual(kit.center.notice?.text, "Pare did not quit.")
        XCTAssertEqual(kit.center.notice?.detail, "Read “2 of 5 uninstalled” first.")
        XCTAssertEqual(kit.center.notice?.staysUntilRead, true)
        kit.center.notice?.action?.run()
        XCTAssertEqual(kit.revealed.last, .apps)
        XCTAssertNil(kit.center.notice)
        XCTAssertEqual(kit.guardian.reply(), .terminateNow, "The next quit is not held back")
    }

    func testATaskThatVanishesWithoutAResultKeepsPareOpen() async throws {
        let kit = QuitKit(uninstall(.progress))
        _ = kit.guardian.reply()
        kit.pressRisky()

        kit.flow.subject.send(nil)
        try await kit.waitUntil { kit.center.notice != nil }

        XCTAssertEqual(kit.quits, 0)
        XCTAssertEqual(kit.windowsShown, 2)
        XCTAssertNil(kit.center.notice?.detail)
    }

    func testAnAnswerToAnOldQuestionDoesNothing() throws {
        let kit = QuitKit(uninstall(.progress))
        _ = kit.guardian.reply()
        let old = try XCTUnwrap(kit.center.quitQuestion?.card)
        old.safe.run()
        _ = kit.guardian.reply()

        old.risky?.run()

        XCTAssertEqual(kit.step, .movingFiles)
    }

    /// Homebrew updated its list next to the clean: the second quit has its own question.
    func testQuitWhenDoneStillAsksAboutHomebrew() async throws {
        let kit = QuitKit(uninstall(.progress))
        _ = kit.activity.beginOperation {}
        _ = kit.guardian.reply()
        XCTAssertEqual(kit.step, .movingFiles)
        kit.pressRisky()

        kit.flow.subject.send(uninstall(.result))
        try await kit.waitUntil { kit.quits > 0 }

        XCTAssertEqual(kit.lastReply, .terminateCancel)
        XCTAssertEqual(kit.step, .homebrewWorking)
    }

    // MARK: - Work without a task screen

    func testARestoreFromHistoryIsNotCutShort() async throws {
        let kit = QuitKit()
        kit.center.setOutsideWork(OutsideWork.restoring)

        XCTAssertEqual(kit.guardian.reply(), .terminateCancel)
        let notice = try XCTUnwrap(kit.center.quitQuestionWithoutScreen?.notice)
        XCTAssertEqual(notice.text, "Pare is still restoring.")
        XCTAssertEqual(notice.detail, "Quit again when it is done.")
        XCTAssertNil(notice.action)
        XCTAssertEqual(kit.windowsShown, 1)

        kit.center.setOutsideWork(nil)
        try await kit.waitUntil { kit.center.quitQuestion == nil }
        XCTAssertNil(kit.center.quitQuestion)
        XCTAssertEqual(kit.guardian.reply(), .terminateNow)
    }

    /// Their commands are programs of their own and end by themselves.
    func testAMaintenanceActionDoesNotHoldTheQuit() {
        let kit = QuitKit()
        kit.center.setOutsideWork("Running: Restart Finder")

        XCTAssertEqual(kit.guardian.reply(), .terminateNow)
    }

    // MARK: - Which card, and which window

    func testTheTasksOwnQuestionWaitsUnderAQuitQuestion() {
        let own = InlineQuestion(
            id: UUID(), title: "Paint didn't quit", detail: "Force quit it?", safe: TaskAction(title: "Cancel", run: {}), risky: nil
        )
        for step in QuitQuestion.Step.allCases {
            let quit = QuitQuestion(id: UUID(), step: step, host: nil) { _ in }
            let isWaiting = step == .stoppingHomebrew || step == .quitsWhenDone
            XCTAssertEqual(QuitQuestion.shown(quit: quit, own: own)?.id, isWaiting ? own.id : quit.id, "\(step)")
            XCTAssertEqual(QuitQuestion.shown(quit: quit, own: nil)?.id, quit.id)
        }
        XCTAssertEqual(QuitQuestion.shown(quit: nil, own: own)?.id, own.id)
        XCTAssertNil(QuitQuestion.shown(quit: nil, own: nil))
    }

    func testAClosedOrMinimisedWindowComesBack() {
        let shown = QuitWindow.State(isVisible: true, isMiniaturized: false)
        let inDock = QuitWindow.State(isVisible: false, isMiniaturized: true)
        let closed = QuitWindow.State(isVisible: false, isMiniaturized: false)

        XCTAssertEqual(QuitWindow.choice(among: [closed, inDock, shown]), .front(2))
        XCTAssertEqual(QuitWindow.choice(among: [closed, inDock]), .restore(1))
        XCTAssertEqual(QuitWindow.choice(among: [closed]), .openNew)
        XCTAssertEqual(QuitWindow.choice(among: []), .openNew)
    }
}
