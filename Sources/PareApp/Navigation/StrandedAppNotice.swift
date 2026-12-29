import AppKit
import PareCore

/// Told at each start while Pare still holds an app that Leave Homebrew did not put back; Pare never moves or deletes it itself.
@MainActor
enum StrandedAppNotice {
    static func showIfNeeded(in tasks: TaskCenter) {
        let apps = CaskLeaveHomebrew.strandedApps()
        guard !apps.isEmpty else { return }
        tasks.show(notice(for: apps) { NSWorkspace.shared.activateFileViewerSelecting($0) })
    }

    /// Showing the copy does not close the notice: what to do with it is said there.
    static func notice(for apps: [URL], reveal: @escaping ([URL]) -> Void) -> ShellNotice {
        ShellNotice(
            id: UUID(), text: title(for: apps) + ".", detail: detail,
            action: ShellNoticeAction(title: "Show in Finder") { reveal(apps) }
        )
    }

    /// The copy can also be a spare: a crash before Homebrew ran leaves the app in its place too.
    nonisolated static let detail = "Leaving Homebrew did not finish. If the app is in its place, this copy can go to the Trash. If not, move it back."

    nonisolated static func title(for apps: [URL]) -> String {
        "Pare still has a copy of " + apps.map(\.lastPathComponent).joined(separator: ", ")
    }
}
