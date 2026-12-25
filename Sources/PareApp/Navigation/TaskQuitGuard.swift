import AppKit
import Combine

/// Answers every quit, also a logout: at once when nothing runs, else with a question on the task's screen.
@MainActor
final class TaskQuitGuard {
    private enum Blocker: Equatable {
        case files(QuitQuestion.Host)
        case restore
        case homebrew(QuitQuestion.Host?)
    }

    /// Homebrew does not tell when it ends, so an open question about it looks.
    private static let lookAgainNanoseconds: UInt64 = 500_000_000
    private static let resultPollNanoseconds: UInt64 = 50_000_000

    private let tasks: TaskCenter
    private let homebrew: HomebrewQuitGuard
    private let showWindow: () -> Void
    private let quit: () -> Void
    /// Quit Anyway, only for the quit it asks for itself.
    private var leavesHomebrewRunning = false
    private var subscription: AnyCancellable?

    init(
        tasks: TaskCenter, homebrew: HomebrewQuitGuard = HomebrewQuitGuard(),
        showWindow: @escaping () -> Void, quit: @escaping () -> Void
    ) {
        self.tasks = tasks
        self.homebrew = homebrew
        self.showWindow = showWindow
        self.quit = quit
        subscription = tasks.$running.map { _ in () }.merge(with: tasks.$outsideWork.map { _ in () })
            .sink { [weak self] in
                // Sent in willSet: the Result and what its flow does after it are in place one turn later.
                Task { @MainActor in self?.workMayHaveEnded() }
            }
    }

    /// Never `.terminateLater`: a card can't be answered while AppKit waits in its modal loop.
    func reply() -> NSApplication.TerminateReply {
        guard let blocker else {
            if !homebrew.isWorking { homebrew.stopReading() }
            return .terminateNow
        }
        // A second ⌘Q shows the open question again; it answers nothing.
        if !isAsked(about: blocker) { ask(about: blocker) }
        showQuestion()
        return .terminateCancel
    }

    // MARK: - What is in the way

    private var blocker: Blocker? {
        let host = tasks.running.map { QuitQuestion.Host(destination: $0.destination, kind: $0.kind) }
        if let host, host.kind.movesFiles { return .files(host) }
        if tasks.outsideWork == OutsideWork.restoring { return .restore }
        // Also while only the Result is awaited: it can name something to repair.
        if let open = tasks.quitQuestion, open.step == .stoppingHomebrew { return .homebrew(open.host) }
        // A held app blocks every quit, whatever was agreed before.
        guard homebrew.isWorking, !leavesHomebrewRunning || homebrew.isHoldingApp else { return nil }
        return .homebrew(host)
    }

    private func isAsked(about blocker: Blocker) -> Bool {
        guard let open = tasks.quitQuestion else { return false }
        switch (blocker, open.step) {
        case (.files(let host), .movingFiles), (.files(let host), .quitsWhenDone): return open.host == host
        case (.restore, .restoring): return true
        case (.homebrew, .homebrewWorking), (.homebrew, .stoppingHomebrew), (.homebrew, .appIsHeld),
             (.homebrew(nil), .homebrewNotStopped): return true
        default: return false
        }
    }

    private func ask(about blocker: Blocker) {
        switch blocker {
        case .files(let host): ask(.movingFiles, host)
        case .restore: ask(.restoring, nil)
        case .homebrew(let host): ask(.homebrewWorking, host)
        }
    }

    // MARK: - The question

    @discardableResult
    private func ask(_ step: QuitQuestion.Step, _ host: QuitQuestion.Host?) -> UUID {
        let id = UUID()
        tasks.askQuit(QuitQuestion(id: id, step: step, host: host) { [weak self] in self?.answer($0, to: id) })
        switch step {
        case .homebrewWorking, .appIsHeld, .homebrewNotStopped: lookAgain(while: id)
        case .stoppingHomebrew, .movingFiles, .quitsWhenDone, .restoring: break
        }
        return id
    }

    private func showQuestion() {
        if let host = tasks.quitQuestion?.host { tasks.reveal(host.destination) }
        showWindow()
    }

    /// Only the question that is open can be answered.
    private func answer(_ isRisky: Bool, to id: UUID) {
        guard let question = tasks.quitQuestion, question.id == id else { return }
        guard isRisky else { return tasks.askQuit(nil) }
        switch question.step {
        case .homebrewWorking: stopHomebrewAndQuit(question.host)
        case .homebrewNotStopped: quitLeavingHomebrewRunning(question.host)
        case .movingFiles:
            ask(.quitsWhenDone, question.host)
            workMayHaveEnded()
        case .stoppingHomebrew, .appIsHeld, .quitsWhenDone, .restoring: return
        }
    }

    private func stopHomebrewAndQuit(_ host: QuitQuestion.Host?) {
        let id = ask(.stoppingHomebrew, host)
        Task { [weak self, homebrew] in
            let outcome = await homebrew.stop()
            if outcome == .stopped { await self?.waitForResult(of: host) }
            // Don't Quit was the answer meanwhile.
            guard let self, tasks.quitQuestion?.id == id else { return }
            switch outcome {
            case .stopped:
                tasks.askQuit(nil)
                if let host, result(of: host)?.needsFollowUp == true { return stayOpen(on: host) }
                return quit()
            case .appIsHeld: ask(.appIsHeld, host)
            case .stillRunning: ask(.homebrewNotStopped, host)
            }
            showQuestion()
        }
    }

    /// The task still reads Homebrew after brew has stopped; not for longer than brew itself gets.
    private func waitForResult(of host: QuitQuestion.Host?) async {
        let deadline = Date().addingTimeInterval(homebrew.stopTimeoutSeconds)
        while isRunning(host), Date() < deadline { try? await Task.sleep(nanoseconds: Self.resultPollNanoseconds) }
    }

    private func quitLeavingHomebrewRunning(_ host: QuitQuestion.Host?) {
        guard !homebrew.isHoldingApp else {
            ask(.appIsHeld, host)
            return
        }
        tasks.askQuit(nil)
        leavesHomebrewRunning = true
        quit()
        // Still here: something else is in the way and asks its own question.
        leavesHomebrewRunning = false
    }

    // MARK: - When the work ends

    private func lookAgain(while id: UUID) {
        Task { [weak self] in
            while self?.tasks.quitQuestion?.id == id {
                self?.workMayHaveEnded()
                try? await Task.sleep(nanoseconds: Self.lookAgainNanoseconds)
            }
        }
    }

    /// An unanswered question goes with its reason and quits nothing.
    private func workMayHaveEnded() {
        guard let question = tasks.quitQuestion else { return }
        let isOver: Bool
        switch question.step {
        case .movingFiles, .quitsWhenDone: isOver = !isRunning(question.host)
        case .restoring: isOver = tasks.outsideWork != OutsideWork.restoring
        case .homebrewWorking, .homebrewNotStopped: isOver = !homebrew.isWorking
        case .appIsHeld: isOver = !homebrew.isHoldingApp
        case .stoppingHomebrew: isOver = false
        }
        guard isOver else { return }
        tasks.askQuit(nil)
        if question.step == .quitsWhenDone, let host = question.host { quitAfter(host) }
    }

    private func isRunning(_ host: QuitQuestion.Host?) -> Bool {
        guard let running = tasks.running else { return false }
        return running.kind == host?.kind && running.destination == host?.destination
    }

    /// Only a Result that leaves nothing to read or do ends the app: the others are on that screen and nowhere else.
    private func quitAfter(_ host: QuitQuestion.Host) {
        guard let status = result(of: host), !status.hasProblems, !status.needsFollowUp else { return stayOpen(on: host) }
        quit()
    }

    private func result(of host: QuitQuestion.Host) -> TaskStatus? {
        tasks.statuses[host.destination].flatMap { $0.kind == host.kind && $0.phase == .result ? $0 : nil }
    }

    private func stayOpen(on host: QuitQuestion.Host) {
        let label = tasks.statuses[host.destination].flatMap { $0.kind == host.kind ? $0.label : nil }
        tasks.show(.stayedOpen(for: label) { [weak tasks] in
            tasks?.reveal(host.destination)
            tasks?.dismissNotice()
        })
        // The window may have been closed or hidden since the answer.
        showWindow()
    }
}

extension TaskKind {
    /// Files are half way until it ends; Homebrew's own runs are stopped with brew's signal instead.
    var movesFiles: Bool {
        switch self {
        case .clean, .diskReview, .uninstall: return true
        case .brewBatch, .leaveHomebrew, .brewCleanup, .appUpdates: return false
        }
    }
}

extension ShellNotice {
    /// Counts as an error, so it stays until it was read.
    static func stayedOpen(for result: String?, show: @escaping () -> Void) -> ShellNotice {
        ShellNotice(
            id: UUID(), text: "Pare did not quit.", detail: result.map { "Read “\($0)” first." },
            action: ShellNoticeAction(title: "Show", run: show)
        )
    }
}
