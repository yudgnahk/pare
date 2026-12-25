import AppKit
import PareCore
import XCTest
@testable import PareApp

/// Quitting while Homebrew works: ask, stop with brew's own signal, wait, and never while Pare holds an app.
@MainActor
final class HomebrewQuitTests: XCTestCase {

    private func brew(_ phase: TaskPhase, _ kind: TaskKind = .brewBatch) -> TaskStatus {
        TaskStatus(destination: .homebrew, kind: kind, phase: phase, label: "Uninstalling 2 apps")
    }

    /// An operation that ends when it is told to stop.
    private func beginStoppable(_ activity: HomebrewActivity, holdsApp: Bool = false) {
        let entry = Entry()
        entry.id = activity.beginOperation(holdsApp: holdsApp) { entry.id.map(activity.end) }
    }

    private final class Entry: @unchecked Sendable { var id: UUID? }

    // MARK: - The two steps

    func testEveryHomebrewTaskIsAskedAboutOnItsScreen() {
        for kind in [TaskKind.brewBatch, .brewCleanup, .leaveHomebrew, .appUpdates] {
            let kit = QuitKit(brew(.progress, kind))
            _ = kit.activity.beginOperation {}

            XCTAssertEqual(kit.guardian.reply(), .terminateCancel)

            let card = kit.center.quitQuestion(in: .homebrew)?.card
            XCTAssertEqual(card?.title, "Homebrew is still working")
            XCTAssertEqual(card?.detail, "Stopping now can leave an app missing or a package half installed.")
            XCTAssertEqual(card?.safe.title, "Keep Working")
            XCTAssertEqual(card?.risky?.title, "Stop and Quit")
            XCTAssertEqual(kit.revealed, [.homebrew])
            kit.pressSafe()
            XCTAssertTrue(kit.activity.isChanging, "Keep Working stops nothing")
            XCTAssertEqual(kit.quits, 0)
        }
    }

    func testStopAndQuitWaitsForTheResultAndThenQuits() async throws {
        let kit = QuitKit(brew(.progress))
        beginStoppable(kit.activity)
        _ = kit.guardian.reply()

        kit.pressRisky()
        XCTAssertEqual(kit.step, .stoppingHomebrew)
        try await kit.settle()
        XCTAssertFalse(kit.activity.isChanging)
        XCTAssertEqual(kit.quits, 0, "The task still reads Homebrew again")
        XCTAssertEqual(kit.guardian.reply(), .terminateCancel, "A second quit does not skip what it will say")
        XCTAssertEqual(kit.step, .stoppingHomebrew)

        var stopped = brew(.result)
        stopped.hasProblems = true
        kit.flow.subject.send(stopped)
        try await kit.waitUntil { kit.quits > 0 }
        XCTAssertEqual(kit.lastReply, .terminateNow, "Stopped as asked is nothing to stay for")
        XCTAssertNil(kit.center.notice)
    }

    func testStopAndQuitStaysOpenOverSomethingToRepair() async throws {
        let kit = QuitKit(brew(.progress))
        beginStoppable(kit.activity)
        _ = kit.guardian.reply()
        kit.pressRisky()
        var broken = brew(.result)
        broken.hasProblems = true
        broken.needsFollowUp = true
        kit.flow.subject.send(broken)
        try await kit.waitUntil { kit.center.notice != nil }

        XCTAssertEqual(kit.center.notice?.text, "Pare did not quit.")
        XCTAssertNil(kit.step)
        XCTAssertEqual(kit.quits, 0)
        XCTAssertEqual(kit.guardian.reply(), .terminateNow, "The next quit goes through")
    }

    func testAReadThatHangsDoesNotHoldTheQuit() async throws {
        let kit = QuitKit(brew(.progress), stopTimeout: 0.3)
        beginStoppable(kit.activity)
        _ = kit.guardian.reply()
        kit.pressRisky()
        try await kit.waitUntil { kit.quits > 0 }
        XCTAssertEqual(kit.lastReply, .terminateNow)
    }

    func testDontQuitWhileStoppingKeepsPareOpen() async throws {
        let kit = QuitKit(brew(.progress))
        let id = kit.activity.beginOperation {}
        _ = kit.guardian.reply()
        kit.pressRisky()

        kit.pressSafe()
        kit.activity.end(id)
        try await kit.settle()

        XCTAssertEqual(kit.quits, 0)
        XCTAssertNil(kit.center.quitQuestion)
    }

    func testBrewThatDoesNotStopIsASecondQuestion() async throws {
        let kit = QuitKit(brew(.progress), stopTimeout: 0.1)
        _ = kit.activity.beginOperation {}
        _ = kit.guardian.reply()
        kit.pressRisky()
        // The run gives up before the guard does, so its Result is what the card stands on.
        kit.flow.subject.send(brew(.result))
        try await kit.waitUntil { kit.step == .homebrewNotStopped }

        let card = kit.center.quitQuestion(in: .homebrew)?.card
        XCTAssertEqual(card?.title, "Homebrew has not stopped yet")
        XCTAssertEqual(card?.detail, "It keeps working after Pare quits.")
        XCTAssertEqual(card?.safe.title, "Don't Quit")
        XCTAssertEqual(card?.risky?.title, "Quit Anyway")
        XCTAssertEqual(kit.windowsShown, 2)

        kit.pressRisky()
        XCTAssertEqual(kit.quits, 1)
        XCTAssertEqual(kit.lastReply, .terminateNow)
        XCTAssertTrue(kit.activity.isChanging)
    }

    /// Quit Anyway agreed to Homebrew only.
    func testQuitAnywayStillWaitsForFiles() async throws {
        let kit = QuitKit(stopTimeout: 0.1)
        _ = kit.activity.beginOperation {}
        _ = kit.guardian.reply()
        kit.pressRisky()
        try await kit.waitUntil { kit.step == .homebrewNotStopped }
        kit.flow.subject.send(TaskStatus(destination: .smartScan, kind: .clean, phase: .progress, label: "Cleaning"))

        kit.pressRisky()

        XCTAssertEqual(kit.lastReply, .terminateCancel)
        XCTAssertEqual(kit.step, .movingFiles)
    }

    // MARK: - A held app

    /// Quitting would leave the user's only copy of the app in Pare's own folder.
    func testPareNeverQuitsWhileItHoldsAnApp() async throws {
        let kit = QuitKit(brew(.progress, .leaveHomebrew), stopTimeout: 0.1)
        let id = kit.activity.beginOperation(holdsApp: true) {}
        _ = kit.guardian.reply()
        kit.pressRisky()
        try await kit.waitUntil { kit.step == .appIsHeld }

        let card = kit.center.quitQuestion(in: .homebrew)?.card
        XCTAssertEqual(card?.title, "Pare can't quit yet")
        XCTAssertEqual(card?.detail, "It still has to put your app back.")
        XCTAssertEqual(card?.safe.title, "Keep Working")
        XCTAssertNil(card?.risky)
        XCTAssertEqual(kit.guardian.reply(), .terminateCancel)
        XCTAssertEqual(kit.step, .appIsHeld)
        XCTAssertEqual(kit.quits, 0)

        kit.activity.end(id)
        try await kit.waitUntil { kit.center.quitQuestion == nil }
        XCTAssertNil(kit.center.quitQuestion)
        XCTAssertEqual(kit.quits, 0, "The user quits again")
    }

    func testQuitAnywayIsRefusedOnceAnAppIsHeld() async throws {
        let kit = QuitKit(stopTimeout: 0.1)
        _ = kit.activity.beginOperation {}
        _ = kit.guardian.reply()
        kit.pressRisky()
        try await kit.waitUntil { kit.step == .homebrewNotStopped }
        _ = kit.activity.beginOperation(holdsApp: true) {}

        kit.pressRisky()

        XCTAssertEqual(kit.quits, 0)
        XCTAssertEqual(kit.step, .appIsHeld)
    }

    // MARK: - Without a task screen

    func testAListUpdateIsAskedAboutInANotice() async throws {
        let kit = QuitKit()
        beginStoppable(kit.activity)

        XCTAssertEqual(kit.guardian.reply(), .terminateCancel)

        let question = try XCTUnwrap(kit.center.quitQuestionWithoutScreen)
        XCTAssertEqual(question.notice.text, "Homebrew is still working.")
        XCTAssertEqual(question.notice.action?.title, "Stop and Quit")
        XCTAssertTrue(kit.revealed.isEmpty, "The notice is on every page")
        question.notice.action?.run()
        XCTAssertEqual(kit.center.quitQuestionWithoutScreen?.notice.action?.title, "Don't Quit")
        try await kit.waitUntil { kit.quits > 0 }
        XCTAssertEqual(kit.lastReply, .terminateNow)
    }

    func testAnUnansweredQuestionGoesWhenHomebrewEnds() async throws {
        let kit = QuitKit()
        let id = kit.activity.beginOperation {}
        _ = kit.guardian.reply()

        kit.activity.end(id)
        try await kit.waitUntil { kit.center.quitQuestion == nil }

        XCTAssertNil(kit.center.quitQuestion)
        XCTAssertEqual(kit.quits, 0)
    }

    /// Done closes the Result under "has not stopped yet"; the question must stay readable.
    func testAQuestionWhoseScreenClosedBecomesANotice() {
        let kit = QuitKit(brew(.progress))
        _ = kit.activity.beginOperation {}
        _ = kit.guardian.reply()
        XCTAssertNil(kit.center.quitQuestionWithoutScreen)

        kit.flow.leaveTask()

        XCTAssertNil(kit.center.quitQuestion(in: .homebrew))
        XCTAssertEqual(kit.center.quitQuestionWithoutScreen?.step, .homebrewWorking)
    }
}
