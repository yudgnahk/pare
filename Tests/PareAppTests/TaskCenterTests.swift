import Combine
import XCTest
@testable import PareApp

@MainActor
final class TaskCenterTests: XCTestCase {

    private final class FakeFlow: TaskFlow {
        let subject: CurrentValueSubject<TaskStatus?, Never>
        private(set) var leaveCount = 0
        private(set) var refreshCount = 0

        init(_ status: TaskStatus? = nil) {
            subject = CurrentValueSubject(status)
        }

        var taskStatus: AnyPublisher<TaskStatus?, Never> { subject.eraseToAnyPublisher() }

        func leaveTask() { leaveCount += 1 }

        func refreshReview() { refreshCount += 1 }
    }

    private func status(
        _ destination: AppDestination, _ kind: TaskKind, _ phase: TaskPhase, label: String = "Working",
        hasProblems: Bool = false
    ) -> TaskStatus {
        TaskStatus(destination: destination, kind: kind, phase: phase, label: label, hasProblems: hasProblems)
    }

    /// The flow is gone when this returns, unless the center kept it.
    private func attachShortLivedFlow(to center: TaskCenter, _ status: TaskStatus) -> () -> Bool {
        let flow = FakeFlow(status)
        center.attach(flow)
        return { [weak flow] in flow == nil }
    }

    // MARK: - Routes and slots

    func testRouteIsPerDestination() {
        let center = TaskCenter()
        let uninstall = FakeFlow(status(.apps, .uninstall, .review))
        center.attach(uninstall)

        XCTAssertEqual(center.route(for: .apps), .task(.uninstall))
        XCTAssertNil(center.route(for: .homebrew))
        XCTAssertTrue(center.flow(for: .apps) === uninstall)
        XCTAssertNil(center.flow(for: .homebrew))
    }

    func testStatusSentAfterAttachIsMirrored() {
        let center = TaskCenter()
        let flow = FakeFlow()
        center.attach(flow)
        XCTAssertNil(center.route(for: .homebrew))

        flow.subject.send(status(.homebrew, .brewCleanup, .review))

        XCTAssertEqual(center.route(for: .homebrew), .task(.brewCleanup))
    }

    func testSecondTaskWaitsForTheSlot() {
        let center = TaskCenter()
        let first = FakeFlow(status(.apps, .uninstall, .review))
        let second = FakeFlow(status(.apps, .appUpdates, .review))
        center.attach(first)
        center.attach(second)

        XCTAssertEqual(center.route(for: .apps), .task(.uninstall))
        XCTAssertTrue(center.flow(for: .apps) === first)

        first.subject.send(nil)

        XCTAssertEqual(center.route(for: .apps), .task(.appUpdates))
        XCTAssertTrue(center.flow(for: .apps) === second)
    }

    func testSlotHolderKeepsItWhenItsStatusChanges() {
        let center = TaskCenter()
        let first = FakeFlow(status(.apps, .uninstall, .review))
        let second = FakeFlow(status(.apps, .appUpdates, .review))
        center.attach(second)
        center.attach(first)

        second.subject.send(status(.apps, .appUpdates, .progress))

        XCTAssertTrue(center.flow(for: .apps) === second)
        XCTAssertEqual(center.statuses[.apps]?.phase, .progress)
    }

    // MARK: - One task in Progress

    func testRunningIsTheTaskInProgress() {
        let center = TaskCenter()
        let review = FakeFlow(status(.apps, .uninstall, .review))
        let work = FakeFlow(status(.homebrew, .brewBatch, .progress, label: "Uninstalling 2 of 5"))
        center.attach(review)
        center.attach(work)

        XCTAssertEqual(center.running?.label, "Uninstalling 2 of 5")

        work.subject.send(status(.homebrew, .brewBatch, .result))

        XCTAssertNil(center.running)
    }

    func testRunningSeesATaskWithoutASlot() {
        let center = TaskCenter()
        let holder = FakeFlow(status(.apps, .uninstall, .review))
        let hidden = FakeFlow(status(.apps, .appUpdates, .progress, label: "Upgrading 4 packages"))
        center.attach(holder)
        center.attach(hidden)

        XCTAssertEqual(center.route(for: .apps), .task(.uninstall))
        XCTAssertEqual(center.running?.kind, .appUpdates)
        XCTAssertEqual(center.busyLabel(excluding: holder), "Upgrading 4 packages")
    }

    func testBusyLabelExcusesOnlyTheAsker() {
        let center = TaskCenter()
        let work = FakeFlow(status(.apps, .uninstall, .progress, label: "Uninstalling 2 of 5"))
        let other = FakeFlow()
        center.attach(work)
        center.attach(other)

        XCTAssertEqual(center.busyLabel(excluding: nil), "Uninstalling 2 of 5")
        XCTAssertEqual(center.busyLabel(excluding: other), "Uninstalling 2 of 5")
        XCTAssertNil(center.busyLabel(excluding: work))
    }

    func testNothingIsBusyWithoutProgress() {
        let center = TaskCenter()
        let review = FakeFlow(status(.apps, .uninstall, .review))
        let done = FakeFlow(status(.homebrew, .brewBatch, .result))
        center.attach(review)
        center.attach(done)

        XCTAssertNil(center.busyLabel(excluding: nil))
        XCTAssertNil(center.running)
    }

    // MARK: - Finish elsewhere, leave, return

    func testTaskThatFinishesElsewhereOnlyChangesItsStatus() {
        let center = TaskCenter()
        let work = FakeFlow(status(.homebrew, .brewBatch, .progress))
        center.attach(work)
        center.open(.exclusions, in: .settings)

        work.subject.send(status(.homebrew, .brewBatch, .result, hasProblems: true))

        XCTAssertEqual(center.statuses[.homebrew]?.phase, .result)
        XCTAssertEqual(center.statuses[.homebrew]?.hasProblems, true)
        XCTAssertEqual(center.route(for: .homebrew), .task(.brewBatch))
        XCTAssertEqual(center.route(for: .settings), .page(.exclusions))
        XCTAssertEqual(center.statuses.count, 1)
        XCTAssertEqual(work.leaveCount, 0)
    }

    func testLeaveIsRefusedInProgress() {
        let center = TaskCenter()
        let flow = FakeFlow(status(.apps, .uninstall, .progress))
        center.attach(flow)

        center.leaveTask(in: .apps)
        XCTAssertEqual(flow.leaveCount, 0)

        flow.subject.send(status(.apps, .uninstall, .result))
        center.leaveTask(in: .apps)
        XCTAssertEqual(flow.leaveCount, 1)
    }

    func testReturnRefreshesOnlyAReview() {
        let center = TaskCenter()
        let flow = FakeFlow(status(.apps, .uninstall, .review))
        center.attach(flow)

        center.didReturn(to: .homebrew)
        XCTAssertEqual(flow.refreshCount, 0)
        center.didReturn(to: .apps)
        XCTAssertEqual(flow.refreshCount, 1)

        flow.subject.send(status(.apps, .uninstall, .progress))
        center.didReturn(to: .apps)
        XCTAssertEqual(flow.refreshCount, 1)
    }

    // MARK: - Sub-pages

    func testSubPageWaitsUnderATaskAndReturns() {
        let center = TaskCenter()
        let flow = FakeFlow()
        center.attach(flow)

        center.open(.attention, in: .smartScan)
        XCTAssertEqual(center.route(for: .smartScan), .page(.attention))

        flow.subject.send(status(.smartScan, .clean, .review))
        XCTAssertEqual(center.route(for: .smartScan), .task(.clean))

        flow.subject.send(nil)
        XCTAssertEqual(center.route(for: .smartScan), .page(.attention))

        center.closePage(in: .smartScan)
        XCTAssertNil(center.route(for: .smartScan))
    }

    func testPathPagesOpenAndCloseInTheDestinationThatAsked() {
        let center = TaskCenter()

        center.open(.exclusions, in: .smartScan)
        center.open(.exclusions, in: .settings)
        center.closePage(in: .smartScan)

        XCTAssertNil(center.route(for: .smartScan))
        XCTAssertEqual(center.route(for: .settings), .page(.exclusions))

        center.open(.projectPaths, in: .settings)
        XCTAssertEqual(center.route(for: .settings), .page(.projectPaths))

        center.closePage(in: .settings)
        XCTAssertNil(center.route(for: .settings))
    }

    func testTaskCoversAPathPageOnlyInItsOwnDestination() {
        let center = TaskCenter()
        let flow = FakeFlow()
        center.attach(flow)
        center.open(.projectPaths, in: .smartScan)
        center.open(.exclusions, in: .settings)

        flow.subject.send(status(.smartScan, .clean, .review))
        XCTAssertEqual(center.route(for: .smartScan), .task(.clean))
        XCTAssertEqual(center.route(for: .settings), .page(.exclusions))

        flow.subject.send(nil)
        XCTAssertEqual(center.route(for: .smartScan), .page(.projectPaths))
    }

    // MARK: - Publishing

    func testEqualValuesDoNotPublish() {
        let center = TaskCenter()
        let flow = FakeFlow()
        var published = 0
        let observation = center.objectWillChange.sink { _ in published += 1 }
        defer { observation.cancel() }

        center.attach(flow)
        center.closePage(in: .apps)
        center.dismissNotice()
        center.setActivity(nil, for: .smartScan)
        XCTAssertEqual(published, 0, "an idle center must not re-render the shell")

        let review = status(.apps, .uninstall, .review)
        flow.subject.send(review)
        let afterStatus = published
        XCTAssertGreaterThan(afterStatus, 0)
        flow.subject.send(review)
        XCTAssertEqual(published, afterStatus)

        center.open(.exclusions, in: .settings)
        let afterPage = published
        center.open(.exclusions, in: .settings)
        XCTAssertEqual(published, afterPage)

        let activity = PageActivity(label: "Scanning")
        center.setActivity(activity, for: .smartScan)
        let afterActivity = published
        center.setActivity(activity, for: .smartScan)
        XCTAssertEqual(published, afterActivity)

        let notice = ShellNotice(id: UUID(), text: "Could not save the list.")
        center.show(notice)
        let afterNotice = published
        center.show(notice)
        XCTAssertEqual(published, afterNotice)
    }

    func testNoticeAndActivityAreStoredAndCleared() {
        let center = TaskCenter()
        let notice = ShellNotice(id: UUID(), text: "Could not save the list.")

        center.show(notice)
        center.setActivity(PageActivity(label: "Scanning", fraction: 0.5), for: .smartScan)
        XCTAssertEqual(center.notice, notice)
        XCTAssertEqual(center.activities[.smartScan]?.fraction, 0.5)

        center.dismissNotice()
        center.setActivity(nil, for: .smartScan)
        XCTAssertNil(center.notice)
        XCTAssertTrue(center.activities.isEmpty)
    }

    // MARK: - Lifetime

    func testFlowIsNotRetained() {
        let center = TaskCenter()
        let isReleased = attachShortLivedFlow(to: center, status(.apps, .uninstall, .progress))

        XCTAssertTrue(isReleased())
    }

    func testReleasedFlowGivesUpItsSlotAtTheNextEvent() {
        let center = TaskCenter()
        let isReleased = attachShortLivedFlow(to: center, status(.apps, .uninstall, .progress))
        let other = FakeFlow()
        center.attach(other)
        XCTAssertTrue(isReleased())
        XCTAssertNil(center.flow(for: .apps))

        other.subject.send(status(.homebrew, .brewCleanup, .review))

        XCTAssertNil(center.route(for: .apps))
        XCTAssertNil(center.running)
        XCTAssertNil(center.busyLabel(excluding: nil))
    }

    func testAttachingTwiceMirrorsOnce() {
        let center = TaskCenter()
        let flow = FakeFlow(status(.apps, .uninstall, .review))
        center.attach(flow)
        center.attach(flow)

        flow.subject.send(nil)

        XCTAssertTrue(center.statuses.isEmpty)
    }

    // MARK: - Outside work and reveal

    func testOutsideWorkIsStoredAndEqualValuesDoNotPublish() {
        let center = TaskCenter()
        var sent = 0
        let watch = center.$outsideWork.dropFirst().sink { _ in sent += 1 }
        defer { watch.cancel() }

        center.setOutsideWork("Cleaning")
        center.setOutsideWork("Cleaning")
        XCTAssertEqual(center.outsideWork, "Cleaning")
        center.setOutsideWork(nil)

        XCTAssertNil(center.outsideWork)
        XCTAssertEqual(sent, 2)
        XCTAssertNil(center.busyLabel(excluding: nil), "Outside work is no task")
    }

    func testRevealAsksTheWindowsAndChangesNothingElse() {
        let center = TaskCenter()
        var asked: [AppDestination] = []
        let watch = center.revealRequests.sink { asked.append($0) }
        defer { watch.cancel() }

        center.reveal(.apps)

        XCTAssertEqual(asked, [.apps])
        XCTAssertTrue(center.statuses.isEmpty)
    }

    func testEveryKindOfRunningWorkIsCutByAQuit() {
        let center = TaskCenter()
        let flow = FakeFlow(status(.apps, .uninstall, .review))
        center.attach(flow)
        XCTAssertNil(center.workCutByQuitting, "a Review waits; nothing runs")

        flow.subject.send(status(.apps, .uninstall, .progress, label: "Uninstalling 2 of 5"))
        XCTAssertEqual(center.workCutByQuitting, "Uninstalling 2 of 5")
        flow.subject.send(status(.apps, .uninstall, .result))
        XCTAssertNil(center.workCutByQuitting)

        center.setOutsideWork(OutsideWork.restoring)
        XCTAssertEqual(center.workCutByQuitting, OutsideWork.restoring)
        center.setOutsideWork(nil)

        center.setActivity(.updatingHomebrewList, for: .homebrew)
        XCTAssertEqual(center.workCutByQuitting, PageActivity.updatingHomebrewList.label)
        center.setActivity(nil, for: .homebrew)
        center.setActivity(.scanning, for: .smartScan)
        XCTAssertNil(center.workCutByQuitting, "a scan just ends")
    }

    func testTheFullDiskAccessButtonSaysWhatItWaitsFor() {
        XCTAssertEqual(
            FullDiskAccessOpenButton.waitingText("Cleaning"), "Waiting for “Cleaning”. macOS quits Pare at the last step."
        )
    }

    func testWaitingTextNamesTheTask() {
        XCTAssertEqual(TaskBusyText.waiting(for: "Uninstalling 2 of 5"), "Waiting for “Uninstalling 2 of 5”.")
    }
}
