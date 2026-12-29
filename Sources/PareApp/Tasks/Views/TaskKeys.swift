import AppKit
import SwiftUI

/// Who answers Esc and Return on a task screen.
struct TaskKeyPlan: Equatable {
    enum Target: Equatable {
        case nothing
        /// Cancel in Review, Done in Result.
        case leave
        case primary
        /// The safe answer of the open inline question.
        case safeAnswer
        /// An armed `InlineConfirm` in the content handles the key itself.
        case content
    }

    let escape: Target
    let enter: Target

    /// A destructive primary, or one that needs a click, never gets Return; Progress gives neither key to the task.
    static func plan(phase: TaskPhase, primary: TaskAction?, hasQuestion: Bool, contentClaimsKeys: Bool) -> TaskKeyPlan {
        if hasQuestion { return TaskKeyPlan(escape: .safeAnswer, enter: .safeAnswer) }
        if contentClaimsKeys { return TaskKeyPlan(escape: .content, enter: .content) }
        switch phase {
        case .review:
            let takesReturn = primary.map { !$0.isDestructive && !$0.needsClick && $0.isEnabled } ?? false
            return TaskKeyPlan(escape: .leave, enter: takesReturn ? .primary : .nothing)
        case .progress:
            return TaskKeyPlan(escape: .nothing, enter: .nothing)
        case .result:
            return TaskKeyPlan(escape: .leave, enter: .leave)
        }
    }
}

/// Invisible Esc and Return buttons; nil leaves the key alone.
struct TaskKeyCatcher: View {
    let onEscape: (() -> Void)?
    let onReturn: (() -> Void)?

    var body: some View {
        ZStack {
            Button("") { onEscape?() }
                .keyboardShortcut(onEscape == nil ? nil : KeyboardShortcut.cancelAction)
                .disabled(onEscape == nil)
            Button("") { onReturn?() }
                .keyboardShortcut(onReturn == nil ? nil : KeyboardShortcut.defaultAction)
                .disabled(onReturn == nil)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

/// True while an armed `InlineConfirm` inside the screen owns Esc and Return.
struct TaskKeyClaimKey: PreferenceKey {
    static let defaultValue = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

private struct TaskQuestionOpenKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// An inline question is open, so nothing in the content may take Esc or Return.
    var taskQuestionOpen: Bool {
        get { self[TaskQuestionOpenKey.self] }
        set { self[TaskQuestionOpenKey.self] = newValue }
    }
}

private struct RunningTaskLabelKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    /// Label of the task in Progress or of Homebrew work without one; pages switch off what must wait for it.
    var runningTaskLabel: String? {
        get { self[RunningTaskLabelKey.self] }
        set { self[RunningTaskLabelKey.self] = newValue }
    }
}

private struct WorkCutByQuittingKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    /// Label of any work that ends half way when macOS quits Pare.
    var workCutByQuitting: String? {
        get { self[WorkCutByQuittingKey.self] }
        set { self[WorkCutByQuittingKey.self] = newValue }
    }
}

/// Gives the pages `runningTaskLabel`, and lets a request to show a destination change this window's selection.
struct TaskCenterReader: ViewModifier {
    @ObservedObject var tasks: TaskCenter
    @Binding var selection: AppDestination

    func body(content: Content) -> some View {
        content
            .environment(\.runningTaskLabel, tasks.busyLabel(excluding: nil))
            .environment(\.workCutByQuitting, tasks.workCutByQuitting)
            .onReceive(tasks.revealRequests) { selection = $0 }
            // A window opened for a quit question was not there when it was revealed.
            .onAppear { if let host = tasks.quitQuestion?.host { selection = host.destination } }
    }
}

extension View {
    /// Off with the reason as its tooltip while a task runs; `help` is the tooltip otherwise.
    func waits(for runningTask: String?, help: String = "") -> some View {
        disabled(runningTask != nil).help(runningTask.map(TaskBusyText.waiting(for:)) ?? help)
    }
}

enum TaskAnnouncer {
    /// One VoiceOver announcement; false without a window to speak from, as in snapshot runs.
    @MainActor
    @discardableResult
    static func post(_ text: String) -> Bool {
        // `NSApp` is nil until something creates the application, as in tests.
        guard let window = NSApp?.keyWindow ?? NSApp?.mainWindow else { return false }
        NSAccessibility.post(
            element: window, notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
        return true
    }
}

enum TaskScreenMetrics {
    /// Calm at 1240 and still inside the smallest window next to the sidebar.
    static let contentMaxWidth: CGFloat = 760
    /// One step above `DisplayScale.headlineTitle`.
    static let titleSize: CGFloat = 24
    /// Above this, row state changes are not animated: animations run again on scroll.
    static let animatedRowLimit = 30
    static let routeRise: CGFloat = 8
}
