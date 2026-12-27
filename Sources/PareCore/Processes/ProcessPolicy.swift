import Darwin
import Foundation

/// Which running processes belong to macOS and what the user calls the rest.
public enum ProcessPolicy {
    /// Apple's bundled apps (Mail, Notes) can be quit and reopened like any other app.
    static let userFacingSystemPrefixes = ["/System/Applications/"]
    private static let pathBufferSize = 4 * Int(MAXPATHLEN) // PROC_PIDPATHINFO_MAXSIZE

    public static func isSystemExecutable(path: String) -> Bool {
        ScanPolicy.isSystemExecutablePath(path)
            && !userFacingSystemPrefixes.contains { path.hasPrefix($0) }
    }

    /// Main program of an app macOS keeps in an `Applications` folder (Safari, Mail, Terminal); its widgets and helpers are not.
    static func isBundledApp(path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map { $0.lowercased() }
        guard parts.first == "system", let app = parts.firstIndex(where: { $0.hasSuffix(".app") }) else { return false }
        return parts[..<app].contains("applications") && parts.count == app + 4 && parts[app + 1] == "contents" && parts[app + 2] == "macos"
    }

    /// The outermost `.app` bundle's name, so Chrome's nested helpers read as "Google Chrome".
    public static func appDisplayName(path: String) -> String? {
        path.split(separator: "/").first { $0.hasSuffix(".app") }.map { String($0.dropLast(".app".count)) }
    }

    /// The process's executable path, or nil when it has exited or is not readable.
    public static func executablePath(pid: Int32) -> String? {
        guard pid > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: pathBufferSize)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(cString: buffer) : nil
    }

    /// Every process id. Throws when the kernel gives no list, so "unknown" never reads as "nothing runs".
    static func allPIDs() throws -> [pid_t] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { throw ProcessSnapshotError.listingFailed(errno: errno) }
        // Headroom for processes spawned between the two calls.
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 256)
        let count = pids.withUnsafeMutableBytes { buffer in
            proc_listallpids(buffer.baseAddress, Int32(buffer.count))
        }
        guard count > 0 else { throw ProcessSnapshotError.listingFailed(errno: errno) }
        return pids.prefix(Int(count)).filter { $0 > 0 }
    }
}
