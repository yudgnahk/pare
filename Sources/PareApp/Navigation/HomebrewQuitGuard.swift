import Foundation
import PareCore

/// Stops Homebrew before a quit and says how that ended; `TaskQuitGuard` asks the questions.
struct HomebrewQuitGuard {
    enum Outcome: Equatable {
        case stopped
        /// Pare may hold the only copy of an app, so it must not quit.
        case appIsHeld
        case stillRunning
    }

    var activity: HomebrewActivity = .shared
    var stopTimeoutSeconds: TimeInterval = 20

    /// Something runs that changes what is installed.
    var isWorking: Bool { activity.isChanging }
    var isHoldingApp: Bool { activity.isHoldingApp }

    /// Brew gets its own Ctrl-C, never SIGTERM; reads that change nothing end too.
    func stop() async -> Outcome {
        activity.stopAll()
        if await activity.waitUntilQuiet(seconds: stopTimeoutSeconds) { return .stopped }
        return isHoldingApp ? .appIsHeld : .stillRunning
    }

    func stopReading() { activity.stopAll() }
}
