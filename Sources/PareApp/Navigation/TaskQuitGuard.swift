import Foundation

/// Keeps Pare open while an uninstall or a clean moves files; the other tasks join when they get a task screen.
@MainActor
struct TaskQuitGuard {
    static let uninstallNotice = "Pare is still uninstalling. Quit again when it is done."
    static let cleanNotice = "Pare is still cleaning. Quit again when it is done."

    /// Nil for a kind whose quit is asked about elsewhere, or not at all yet.
    static func notice(for kind: TaskKind) -> String? {
        switch kind {
        case .uninstall: return uninstallNotice
        case .clean, .diskReview: return cleanNotice
        case .brewBatch, .leaveHomebrew, .brewCleanup, .appUpdates: return nil
        }
    }

    let tasks: TaskCenter

    /// True when quitting has to wait; the window then shows the task and says why.
    func refusesQuit() -> Bool {
        guard let running = tasks.running else { return false }
        tasks.reveal(running.destination)
        // Homebrew's run is asked about once, by `HomebrewQuitGuard`, which stops brew and waits for it.
        guard let words = Self.notice(for: running.kind) else { return false }
        tasks.show(ShellNotice(id: UUID(), text: running.quitNotice ?? words, isError: false, whileRunning: running.kind))
        return true
    }
}
