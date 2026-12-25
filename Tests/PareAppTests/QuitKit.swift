import AppKit
import Combine
import PareCore
@testable import PareApp

/// A quit guard over a real task center whose window and quit only count.
@MainActor
final class QuitKit {
    /// A task that goes where the test sends it.
    final class Flow: TaskFlow {
        let subject: CurrentValueSubject<TaskStatus?, Never>

        init(_ status: TaskStatus? = nil) { subject = CurrentValueSubject(status) }

        var taskStatus: AnyPublisher<TaskStatus?, Never> { subject.eraseToAnyPublisher() }
        func leaveTask() { subject.send(nil) }
        func refreshReview() {}
    }

    let center: TaskCenter
    let activity: HomebrewActivity
    let flow: Flow
    private(set) var windowsShown = 0
    private(set) var quits = 0
    /// What the guard answers when Pare asks to quit by itself, as AppKit does inside `terminate`.
    private(set) var lastReply: NSApplication.TerminateReply?
    private(set) var revealed: [AppDestination] = []
    private var watch: AnyCancellable?
    private(set) var guardian: TaskQuitGuard!

    /// `center` nil makes an empty one; no kit ever reads the shared Homebrew activity.
    init(
        _ status: TaskStatus? = nil, center: TaskCenter? = nil, activity: HomebrewActivity = HomebrewActivity(),
        stopTimeout: TimeInterval = 5
    ) {
        let center = center ?? TaskCenter()
        self.center = center
        self.activity = activity
        flow = Flow(status)
        center.attach(flow)
        watch = center.revealRequests.sink { [weak self] in self?.revealed.append($0) }
        guardian = TaskQuitGuard(
            tasks: center, homebrew: HomebrewQuitGuard(activity: activity, stopTimeoutSeconds: stopTimeout),
            showWindow: { [weak self] in self?.windowsShown += 1 },
            quit: { [weak self] in
                self?.quits += 1
                self?.lastReply = self?.guardian.reply()
            }
        )
    }

    var step: QuitQuestion.Step? { center.quitQuestion?.step }

    /// The question's second button, as the card has it.
    func pressRisky() { center.quitQuestion?.card.risky?.run() }

    /// The first button, Return and Esc.
    func pressSafe() { center.quitQuestion?.card.safe.run() }

    func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<250 where !condition() { try await Task.sleep(nanoseconds: 20_000_000) }
    }

    /// Long enough for the guard to look at a change it was sent.
    func settle() async throws { try await Task.sleep(nanoseconds: 100_000_000) }
}
