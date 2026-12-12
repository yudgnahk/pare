import AppKit
import PareCore

/// Opens agents in Paseo's desktop app by bundle id, so no other app that claims `paseo://` gets the link.
struct PaseoLauncher {
    var appURL: () -> URL?
    var serverID: () -> String?
    /// Opens the link in the app, or just activates the app when the link is nil.
    var openInApp: (_ link: URL?, _ app: URL) -> Void

    static var live: PaseoLauncher {
        PaseoLauncher(
            appURL: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: PaseoDeepLink.appBundleIdentifier) },
            serverID: { PaseoDeepLink.readServerID() },
            openInApp: { link, app in
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                if let link {
                    NSWorkspace.shared.open([link], withApplicationAt: app, configuration: configuration, completionHandler: nil)
                } else {
                    NSWorkspace.shared.openApplication(at: app, configuration: configuration, completionHandler: nil)
                }
            }
        )
    }

    /// An unreadable server id still brings Paseo forward, just without jumping to the agent.
    func open(agentID: UUID) {
        guard let app = appURL() else { return }
        openInApp(serverID().flatMap { PaseoDeepLink.agentURL(serverID: $0, agentID: agentID) }, app)
    }
}
