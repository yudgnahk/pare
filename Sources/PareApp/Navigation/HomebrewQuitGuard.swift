import AppKit
import PareCore

/// Asks before quitting while Homebrew changes something, and waits until it has really stopped.
@MainActor
struct HomebrewQuitGuard {
    var activity: HomebrewActivity = .shared
    var stopTimeoutSeconds: TimeInterval = 20
    var confirmStop: @MainActor () -> Bool = {
        ask(title: "Homebrew is still working", detail: "Stopping now can leave an app missing or a package half installed.",
            first: "Keep Working", second: "Stop and Quit")
    }
    var explainAppIsHeld: @MainActor () -> Void = {
        let alert = NSAlert()
        alert.messageText = "Pare can't quit yet"
        alert.informativeText = "It still has to put your app back. Try again in a moment."
        alert.runModal()
    }
    var confirmLeavingItRunning: @MainActor () -> Bool = {
        ask(title: "Homebrew has not stopped yet", detail: "It keeps working after Pare quits.",
            first: "Don't Quit", second: "Quit Anyway")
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
            if !hasStopped, activity.isHoldingApp {
                explainAppIsHeld()
                return later(false)
            }
            later(hasStopped || confirmLeavingItRunning())
        }
        return .terminateLater
    }

    /// Return picks the first button; true means the second.
    static func ask(title: String, detail: String, first: String, second: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: first)
        alert.addButton(withTitle: second)
        return alert.runModal() == .alertSecondButtonReturn
    }
}
