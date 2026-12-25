import Combine
import Foundation

enum TaskKind: String, CaseIterable, Sendable {
    case clean, diskReview, uninstall
    /// Homebrew uninstall and adopt; every upgrade is `appUpdates`.
    case brewBatch
    case leaveHomebrew, brewCleanup
    /// Every upgrade, from Homebrew or Apps.
    case appUpdates
}

enum TaskPhase: Equatable, Sendable { case review, progress, result }

/// What the shell and the sidebar need to know about one task; published by its view model.
struct TaskStatus: Equatable, Sendable {
    /// Whose content area the task replaces.
    let destination: AppDestination
    let kind: TaskKind
    let phase: TaskPhase
    /// "Uninstalling 2 of 5": sidebar tooltip and the busy line of other tasks.
    let label: String
    /// Nil when the amount of work is unknown.
    var fraction: Double? = nil
    /// An inline question waits.
    var needsAnswer = false
    /// A Result with kept or failed items.
    var hasProblems = false
    /// Said when a quit has to wait for this task; nil means the words of its kind.
    var quitNotice: String? = nil
}

/// A view model whose work shows on a task screen.
@MainActor
protocol TaskFlow: AnyObject {
    /// Nil means no task.
    var taskStatus: AnyPublisher<TaskStatus?, Never> { get }
    /// Cancel in Review, Done in Result; ignored in Progress.
    func leaveTask()
    /// Runs when its Review screen shows again after the user was elsewhere.
    func refreshReview()
}

/// Nil when work may start now; else the label of what runs.
typealias BusyCheck = @MainActor () -> String?

enum TaskBusyText {
    /// Why a button is off, or why a click did nothing.
    static func waiting(for label: String) -> String { "Waiting for “\(label)”." }
}

/// A page that replaces a destination's content but has no phases.
enum SubPage: String, Sendable { case exclusions, projectPaths, attention }

enum DetailRoute: Equatable, Sendable { case task(TaskKind), page(SubPage) }

/// Work without a task screen (a scan, a maintenance run); the sidebar mark only.
struct PageActivity: Equatable, Sendable {
    let label: String
    var fraction: Double? = nil
}

/// One row of Progress and Result.
struct TaskItem: Identifiable, Equatable {
    enum State: Equatable {
        case waiting
        case running(fraction: Double?, note: String?)
        /// Its work ended, and nothing has checked yet what it changed.
        case ended(note: String)
        case done(note: String?)
        /// Done, with something kept.
        case partly(note: String)
        /// Not done, nothing changed.
        case kept(reason: String)
        case failed(reason: String, canRetry: Bool)
    }

    let id: String
    let title: String
    /// An app bundle whose icon to show; else `symbol`.
    var iconPath: String? = nil
    var symbol: String? = nil
    var state: State
    /// Shown when the row is opened.
    var lines: [TaskItemLine] = []
    var action: TaskItemAction? = nil
}

/// One path or reason under an opened row or group.
struct TaskItemLine: Identifiable, Equatable {
    let id: String
    let title: String
    var path: String? = nil
    /// Why it was kept or failed; never dropped from the row.
    var note: String? = nil
    var showsFinder = false
}

/// The one button of a row: "Quit and Continue", "Retry".
struct TaskItemAction: Equatable {
    let title: String
    let run: () -> Void

    // A closure can't be compared; the title is what the row draws.
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.title == rhs.title }
}

struct TaskAction {
    let title: String
    var symbol: String? = nil
    var isDestructive = false
    /// Never on Return, though not destructive: it can still cost unsaved work.
    var needsClick = false
    var isEnabled = true
    /// Tooltip for what the title can't say.
    var help: String? = nil
    let run: () -> Void
}

/// Review: `primary` and extras. Progress: `secondary` holds Stop. Result: Undo, Try Again. The frame adds Cancel and Done.
struct TaskFooterModel {
    /// Why the primary is off, or what happens next.
    var note: String? = nil
    var secondary: [TaskAction] = []
    /// Shown in Review only.
    var primary: TaskAction? = nil
    /// Review only: "Done" where nothing is asked, so there is nothing to cancel.
    var leaveTitle = "Cancel"
    /// What can't be taken back; stays in view above the buttons and is never cut.
    var warnings: [String] = []
    /// What the user has to do elsewhere, with its command; stays in view above the warnings.
    var commands: [TaskCommand] = []
    /// Review only: the primary arms it, and the button row turns into its question.
    var confirm: TaskConfirm? = nil
}

/// A second look in the footer. Cancel has Esc and Return; the other answer needs a click.
struct TaskConfirm {
    let question: String
    let confirmTitle: String
    /// Held by the flow, so a changed Review can close the question.
    let isArmed: Bool
    let setArmed: (Bool) -> Void
    let run: () -> Void
}

/// Commands to run in Terminal, and why.
struct TaskCommand: Equatable, Identifiable {
    let title: String
    let commands: [String]
    var id: String { title }
}

struct TaskHeaderModel: Equatable {
    /// Title of the page Back returns to.
    let backTitle: String
    let title: String
    /// One line under the title.
    var facts: String? = nil
    /// Read by VoiceOver on appear and on each phase change.
    let announcement: String
    /// Tooltip of the facts line; nil shows the line itself.
    var factsHelp: String? = nil
}

/// A second question inside a task; the safe answer has Return and Esc.
struct InlineQuestion: Identifiable {
    let id: UUID
    let title: String
    let detail: String
    let safe: TaskAction
    /// Nil when the only answer is to wait.
    let risky: TaskAction?
}

struct ShellNoticeAction {
    let title: String
    let run: () -> Void
}

/// Pinned to the bottom of the window's content area until it is dismissed; never on a timer.
struct ShellNotice: Identifiable, Equatable {
    let id: UUID
    let text: String
    /// The reason or what to do, under the text.
    var detail: String? = nil
    var isError = true
    var action: ShellNoticeAction? = nil
    /// Set when the notice is only true while a task of this kind is in Progress; it leaves with it.
    var whileRunning: TaskKind? = nil

    /// An error is only gone once the user closed it.
    var staysUntilRead: Bool { isError && whileRunning == nil }

    var spokenText: String { [text, detail].compactMap { $0 }.joined(separator: " ") }

    // The action is a closure; a notice is its id.
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}
