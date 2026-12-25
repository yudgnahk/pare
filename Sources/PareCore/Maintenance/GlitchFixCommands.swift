import Foundation

/// A fixed command; no part of it comes from the user or from the disk.
struct MaintenanceCommand: Sendable, Equatable {
    let executable: String
    let arguments: [String]

    var text: String { ([executable] + arguments).joined(separator: " ") }

    static let resetQuickLook = MaintenanceCommand(executable: "/usr/bin/qlmanage", arguments: ["-r"])
    static let clearThumbnails = MaintenanceCommand(executable: "/usr/bin/qlmanage", arguments: ["-r", "cache"])
    static let listDiskImages = MaintenanceCommand(executable: "/usr/bin/hdiutil", arguments: ["info", "-plist"])

    /// Never `-force`; nil unless `device` names exactly one whole disk.
    static func detach(_ device: String) -> MaintenanceCommand? {
        let prefix = "/dev/disk"
        let number = device.dropFirst(prefix.count)
        guard device.hasPrefix(prefix), !number.isEmpty,
              number.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return MaintenanceCommand(executable: "/usr/bin/hdiutil", arguments: ["detach", device])
    }
}

/// A process of the user's session that launchd starts again after it quits.
struct RestartTarget: Sendable, Equatable {
    let processName: String
    /// What the user calls it, as it reads inside a sentence.
    let label: String
    /// No `KeepAlive` in its launchd job: it stays away until something asks for it.
    let startsOnDemand: Bool
}

/// The processes one "Fix glitches" action asks to quit.
// Never `pboard` (it holds the clipboard), `sharingd` (AirDrop transfers) or `imklaunchagent` (input methods).
struct ProcessRestart: Sendable, Equatable {
    let progress: String
    let notRunning: String
    let targets: [RestartTarget]

    /// No signal option, so `killall` sends SIGTERM.
    var command: MaintenanceCommand {
        MaintenanceCommand(executable: "/usr/bin/killall", arguments: targets.map(\.processName))
    }

    static let notificationCenter = ProcessRestart(
        progress: "Restarting Notification Center…",
        notRunning: "Notification Center is not running.",
        targets: [
            RestartTarget(processName: "NotificationCenter", label: "Notification Center", startsOnDemand: false),
        ]
    )

    static let universalClipboard = ProcessRestart(
        progress: "Restarting Universal Clipboard…",
        notRunning: "Universal Clipboard is not running.",
        targets: [
            RestartTarget(processName: "useractivityd", label: "Universal Clipboard", startsOnDemand: true),
        ]
    )

    static let inputMenu = ProcessRestart(
        progress: "Restarting the input menu…",
        notRunning: "The input menu is not running.",
        targets: [
            RestartTarget(processName: "TextInputMenuAgent", label: "the input menu", startsOnDemand: false),
            RestartTarget(processName: "TextInputSwitcher", label: "the input switcher", startsOnDemand: true),
        ]
    )
}
