import AppKit
import PareCore

/// Told at each start while Pare still holds an app that Leave Homebrew did not put back; Pare never moves or deletes it itself.
@MainActor
enum StrandedAppNotice {
    static func showIfNeeded() {
        let apps = CaskLeaveHomebrew.strandedApps()
        guard !apps.isEmpty else { return }
        let isLater = HomebrewQuitGuard.ask(title: title(for: apps), detail: detail, first: "Show in Finder", second: "Not Now")
        if !isLater { NSWorkspace.shared.activateFileViewerSelecting(apps) }
    }

    /// The copy can also be a spare: a crash before Homebrew ran leaves the app in its place too.
    nonisolated static let detail = "Leaving Homebrew did not finish. If the app is in its place, this copy can go to the Trash. If not, move it back."

    nonisolated static func title(for apps: [URL]) -> String {
        "Pare still has a copy of " + apps.map(\.lastPathComponent).joined(separator: ", ")
    }
}
