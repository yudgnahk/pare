import AppKit
import PareCore

/// Apps get a normal Quit (they can save or ask); everything else gets SIGTERM, or SIGKILL when forced.
struct AppProcessSignaller: ProcessSignalling {
    func terminate(pid: Int32, force: Bool) -> Int32 {
        if let app = NSRunningApplication(processIdentifier: pid), app.bundleURL != nil {
            if force ? app.forceTerminate() : app.terminate() { return 0 }
        }
        return POSIXProcessSignaller().terminate(pid: pid, force: force)
    }
}
