import AppKit
import PareCore

/// Apps get a normal Quit (they can save or ask); everything else gets SIGTERM, or SIGKILL when forced.
struct AppProcessSignaller: ProcessSignalling {
    /// False never falls back to SIGTERM, which ends an app without asking about unsaved work.
    var signalsUnaskableApps = true

    func terminate(pid: Int32, force: Bool) -> Int32 {
        if let app = NSRunningApplication(processIdentifier: pid), app.bundleURL != nil {
            if force ? app.forceTerminate() : app.terminate() { return 0 }
        }
        guard force || signalsUnaskableApps else { return EPERM }
        return POSIXProcessSignaller().terminate(pid: pid, force: force)
    }
}
