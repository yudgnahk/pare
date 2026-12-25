#if DEBUG
import PareCore
import SwiftUI

/// Leave Homebrew on the task screen: Review, the force-quit question, and two Results; `10w` to `10z`.
extension SnapshotRenderer {
    static var homebrewLeaveScenes: [Scene] {
        [
            leave("10w-homebrew-leave-review") { $0.requestLeaveHomebrew(cask: tidepool) },
            leave("10x-homebrew-leave-question") { model in
                model.applySnapshotLeave(
                    BrewLeaveTask(cask: tidepool).started(), state: .running(label: "Leaving Homebrew: tidepool…"),
                    log: ["Asking Tidepool to quit…"]
                )
                // Never answered: the scene ends with the question open.
                Task { _ = await model.askForceQuit(of: ["Tidepool"]) }
            },
            leave("10y-homebrew-leave-left") { model in
                model.applySnapshotLeave(
                    BrewLeaveTask(cask: tidepool).started(), state: .succeeded,
                    log: leaveLog + ["Left Homebrew: tidepool. App remains installed."], summary: [BrewLeaveText.left("tidepool")]
                )
            },
            leave("10z-homebrew-leave-kept-copy") { model in
                let failure = CaskLeaveError.restoreFailed(
                    path: appPath, message: "“Tidepool.app” couldn’t be moved to “Applications”. A copy is at \(copy.path)."
                ).localizedDescription
                model.applySnapshotLeave(
                    BrewLeaveTask(cask: tidepool).started().keeping([copy]), state: .failed(failure),
                    log: leaveLog + ["Restore failed. Staged copy kept at: \(copy.deletingLastPathComponent().path)", failure]
                )
            },
        ]
    }

    private static let appPath = "/Applications/Tidepool.app"
    private static let copy = URL(
        fileURLWithPath: "/Users/sam/Library/Application Support/Pare/leaving/pare-leave-tidepool-4F2A61C0/0/Tidepool.app"
    )
    private static let leaveLog = [
        "Staging 1 app(s) for tidepool…", "Staged Tidepool.app", "Running brew uninstall --cask tidepool (no zap)…",
        "Restoring app(s) to original locations…",
    ]

    /// A cask with steps of its own, so the Review shows every line it can have.
    private static var tidepool: BrewCask {
        BrewCask(
            token: "tidepool", version: "2.4.1", autoUpdates: true, installedAppNames: ["Tidepool.app"], installDate: nil,
            installedAppPaths: [appPath], canLeaveHomebrew: true, removesLaunchItems: true,
            closedAppIDs: ["com.example.tidepool"], sendsSignals: true
        )
    }

    private static func leave(_ name: String, prepare: @escaping @MainActor (HomebrewManagerViewModel) -> Void) -> Scene {
        Scene(name: name, destination: .homebrew, width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight) { store in
            store.homebrew.selectedTab = .casks
            prepare(store.homebrew)
        }
    }
}
#endif
