import AppKit
import PareCore

/// Asks before quitting while Homebrew changes something, and waits until it has really stopped.
@MainActor
struct HomebrewQuitGuard {
    var activity: HomebrewActivity = .shared
    var stopTimeoutSeconds: TimeInterval = 20
    var confirmStop: @MainActor () -> Bool = {
        ask(title: "Homebrew is still working", detail: "Stopping now can leave an app missing or a package half installed.",
            stay: "Keep Working", quit: "Stop and Quit")
    }
    var confirmLeavingItRunning: @MainActor () -> Bool = {
        ask(title: "Homebrew has not stopped yet", detail: "It keeps working after Pare quits.",
            stay: "Don't Quit", quit: "Quit Anyway")
    }

    /// `later` gets the answer when this returns `.terminateLater`.
    func reply(later: @escaping @MainActor (Bool) -> Void) -> NSApplication.TerminateReply {
        guard activity.isChanging else {
            activity.stopAll()
            return .terminateNow
        }
        guard confirmStop() else { return .terminateCancel }
        activity.stopAll()
        Task { @MainActor in
            let hasStopped = await activity.waitUntilQuiet(seconds: stopTimeoutSeconds)
            later(hasStopped || confirmLeavingItRunning())
        }
        return .terminateLater
    }

    /// Return keeps Pare open.
    private static func ask(title: String, detail: String, stay: String, quit: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: stay)
        alert.addButton(withTitle: quit)
        return alert.runModal() == .alertSecondButtonReturn
    }
}
