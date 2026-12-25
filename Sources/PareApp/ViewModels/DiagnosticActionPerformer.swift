import AppKit
import PareCore

/// Carries out a diagnostic note's button. Every action only opens something; nothing is changed.
@MainActor
struct DiagnosticActionPerformer {
    static let activityMonitorBundleID = "com.apple.ActivityMonitor"

    var openFirst: ([URL]) -> Void = Self.openFirstAvailable
    var reveal: (String) -> Void
    /// Activity Monitor until the Processes tab can take a filter.
    var showProcesses: ([Int32]) -> Void = { _ in Self.openActivityMonitor() }
    var copy: (String) -> Void = { Self.copyToPasteboard($0) }
    /// Takes a bundle ID; only opens, never quits or relaunches.
    var openApp: (String) -> Void = { Self.openApplication(bundleID: $0) }

    func perform(_ action: DiagnosticAction) {
        switch action {
        case .showProcesses(let pids): showProcesses(pids)
        case .openLoginItems: openFirst(SystemSettingsLinks.loginItems)
        case .revealInFinder(let path): reveal(path)
        case .openICloudStorage: openFirst(SystemSettingsLinks.iCloudStorage)
        case .openDockerDesktop: openFirst(DockerDesktopLinks.dashboard)
        case .copyCommand(let command): copy(command)
        case .openApp(let bundleID, _): openApp(bundleID)
        }
    }

    static func title(for action: DiagnosticAction) -> String {
        switch action {
        case .showProcesses: return "Activity Monitor"
        case .openLoginItems: return "Login Items"
        case .revealInFinder: return "Show in Finder"
        case .openICloudStorage: return "iCloud Storage"
        case .openDockerDesktop: return "Docker Desktop"
        case .copyCommand: return "Copy Command"
        case .openApp(_, let name): return "Open \(name)"
        }
    }

    private static func openFirstAvailable(_ urls: [URL]) {
        for url in urls where NSWorkspace.shared.open(url) { return }
    }

    private static func openActivityMonitor() {
        openApplication(bundleID: activityMonitorBundleID)
    }

    private static func openApplication(bundleID: String) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    private static func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
