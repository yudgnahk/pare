import SwiftUI

/// Why Pare did not quit at once, asked on the screen of the task it is about.
struct QuitQuestion: Identifiable {
    enum Step: CaseIterable {
        case homebrewWorking
        /// Stop and Quit was chosen; waits for brew.
        case stoppingHomebrew
        case appIsHeld, homebrewNotStopped
        case movingFiles
        /// Quit When Done was chosen; the end of the task ends the app.
        case quitsWhenDone
        /// A restore from History, which has no task screen.
        case restoring
    }

    /// The task whose screen shows the question.
    struct Host: Equatable {
        let destination: AppDestination
        let kind: TaskKind
    }

    let id: UUID
    let step: Step
    /// Nil for work without a task screen; the shell then shows a notice.
    let host: Host?
    /// False is the safe answer: Pare stays open and nothing is stopped.
    let answer: (Bool) -> Void

    /// The one card a task screen shows. A waiting step gives way to the task's own question, which stays open under the others.
    static func shown(quit: QuitQuestion?, own: InlineQuestion?) -> InlineQuestion? {
        guard let quit else { return own }
        return quit.step.asks ? quit.card : own ?? quit.card
    }

    var card: InlineQuestion {
        InlineQuestion(
            id: id, title: step.title, detail: step.detail,
            safe: TaskAction(title: step.safeTitle) { answer(false) },
            risky: step.riskyTitle.map { TaskAction(title: $0, isDestructive: step.stopsWork) { answer(true) } }
        )
    }

    /// Closing the notice is the safe answer too.
    @MainActor
    var notice: ShellNotice {
        let title = step.riskyTitle ?? (step.asks ? nil : step.safeTitle)
        return ShellNotice(
            id: id, text: step.title + ".", detail: step.detail, isError: step.asks,
            action: title.map { title in
                // The next step puts another button under the pointer.
                ShellNoticeAction(title: title) { RepeatedClick.ignoring { answer(step.riskyTitle != nil) } }
            }
        )
    }
}

extension QuitQuestion.Step {
    /// False while Pare only waits after an answer.
    var asks: Bool { self != .stoppingHomebrew && self != .quitsWhenDone }

    var stopsWork: Bool { self == .homebrewWorking || self == .homebrewNotStopped }

    var title: String {
        switch self {
        case .homebrewWorking: return "Homebrew is still working"
        case .stoppingHomebrew: return "Stopping Homebrew"
        case .appIsHeld: return "Pare can't quit yet"
        case .homebrewNotStopped: return "Homebrew has not stopped yet"
        case .movingFiles: return "Pare is still moving files"
        case .quitsWhenDone: return "Pare quits when this is done"
        case .restoring: return "Pare is still restoring"
        }
    }

    var detail: String {
        switch self {
        case .homebrewWorking: return "Stopping now can leave an app missing or a package half installed."
        case .stoppingHomebrew: return "Pare quits when it has stopped."
        case .appIsHeld: return "It still has to put your app back."
        case .homebrewNotStopped: return "It keeps working after Pare quits."
        case .movingFiles: return "Pare can quit when this is done."
        case .quitsWhenDone: return "It stays open if something needs your attention."
        case .restoring: return "Quit again when it is done."
        }
    }

    var safeTitle: String {
        switch self {
        case .homebrewWorking, .appIsHeld, .movingFiles, .restoring: return "Keep Working"
        case .stoppingHomebrew, .homebrewNotStopped, .quitsWhenDone: return "Don't Quit"
        }
    }

    /// Nil when the only answer is to wait.
    var riskyTitle: String? {
        switch self {
        case .homebrewWorking: return "Stop and Quit"
        case .homebrewNotStopped: return "Quit Anyway"
        case .movingFiles: return "Quit When Done"
        case .stoppingHomebrew, .appIsHeld, .quitsWhenDone, .restoring: return nil
        }
    }
}

private struct QuitQuestionKey: EnvironmentKey {
    static var defaultValue: QuitQuestion? { nil }
}

extension EnvironmentValues {
    /// The quit question about the task on screen; `TaskScreen` draws it.
    var quitQuestion: QuitQuestion? {
        get { self[QuitQuestionKey.self] }
        set { self[QuitQuestionKey.self] = newValue }
    }
}
