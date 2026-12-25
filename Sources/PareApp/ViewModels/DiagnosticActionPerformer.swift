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
    /// Puts the command on the pasteboard; Pare never runs it.
    var copy: (String) -> Void = { Self.write($0, to: .general) }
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

    nonisolated static func title(for action: DiagnosticAction) -> String {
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

    /// What the title can't say; nil for most.
    nonisolated static func help(for action: DiagnosticAction) -> String? {
        switch action {
        case .openDockerDesktop: return "Starts Docker's VM."
        case .copyCommand: return "Copies the command. Pare never runs it."
        case .showProcesses, .openLoginItems, .revealInFinder, .openICloudStorage, .openApp: return nil
        }
    }

    /// True when an `Open <name>` button has an app to open.
    nonisolated static func isInstalled(bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    nonisolated static func write(_ text: String, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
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
}
