import Foundation

/// Keeps Pare open while an uninstall moves files; the other tasks join when they get a task screen.
@MainActor
struct TaskQuitGuard {
    static let uninstallNotice = "Pare is still uninstalling. Quit again when it is done."

    let tasks: TaskCenter

    /// True when quitting has to wait; the window then shows the task and says why.
    func refusesQuit() -> Bool {
        guard let running = tasks.running else { return false }
        tasks.reveal(running.destination)
        // Homebrew's run is asked about once, by `HomebrewQuitGuard`, which stops brew and waits for it.
        guard running.kind == .uninstall else { return false }
        tasks.show(ShellNotice(id: UUID(), text: running.quitNotice ?? Self.uninstallNotice, isError: false, whileRunning: running.kind))
        return true
    }
}
