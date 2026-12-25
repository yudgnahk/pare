import Foundation

/// What the user must agree to before an action runs.
public struct MaintenanceConfirmation: Sendable, Equatable {
    public let message: String
    public let button: String
    /// Exact command, shown below the message; nil when naming it would not help.
    public let command: String?

    public init(message: String, button: String, command: String? = nil) {
        self.message = message
        self.button = button
        self.command = command
    }
}

/// Metadata for a single one-shot maintenance action.
/// No closures — execution lives in `MaintenanceRunner`.
public struct MaintenanceAction: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let description: String
    /// Exact command and guarantees, shown as a tooltip.
    public let detail: String?
    public let systemImage: String
    /// Rough wall-clock estimate shown as a hint to the user.
    public let estimatedSeconds: Int
    public let requiresSudo: Bool
    /// Asked before running; nil runs at once.
    public let confirmation: MaintenanceConfirmation?

    public init(
        id: String,
        title: String,
        description: String,
        detail: String? = nil,
        systemImage: String,
        estimatedSeconds: Int,
        requiresSudo: Bool = false,
        confirmation: MaintenanceConfirmation? = nil
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.detail = detail
        self.systemImage = systemImage
        self.estimatedSeconds = estimatedSeconds
        self.requiresSudo = requiresSudo
        self.confirmation = confirmation
    }

    public var isDocker: Bool { id.hasPrefix("docker-") }
}

/// Actions shown together under one heading.
public struct MaintenanceSection: Identifiable, Sendable, Equatable {
    public let title: String
    public let actions: [MaintenanceAction]

    public var id: String { title }

    public init(title: String, actions: [MaintenanceAction]) {
        self.title = title
        self.actions = actions
    }
}

/// Every maintenance action; `docker-` ones stay hidden unless a local-socket Docker daemon answers.
// No `docker builder prune`: a `builder` alias in config.json reroutes it to any plugin.
// No Launch Services rebuild: it drops VPN tunnels and forces a Spotlight reindex.
public enum MaintenanceCatalog {
    public static let restartFinder = MaintenanceAction(
        id: "restart-finder",
        title: "Restart Finder",
        description: "Fixes frozen icons and sidebar glitches.",
        detail: "Kills and relaunches Finder.",
        systemImage: "macwindow.badge.plus",
        estimatedSeconds: 3,
        confirmation: MaintenanceConfirmation(message: "Stops any copy in progress.", button: "Restart")
    )

    public static let restartNotificationCenter = MaintenanceAction(
        id: "restart-notification-center",
        title: "Restart Notification Center",
        description: "For stuck notifications or widgets.",
        detail: "Runs: \(ProcessRestart.notificationCenter.command.text)",
        systemImage: "bell.badge",
        estimatedSeconds: 3
    )

    public static let restartUniversalClipboard = MaintenanceAction(
        id: "restart-universal-clipboard",
        title: "Restart Universal Clipboard",
        description: "For failed copying between devices or Handoff.",
        detail: "Runs: \(ProcessRestart.universalClipboard.command.text)",
        systemImage: "doc.on.clipboard",
        estimatedSeconds: 5,
        confirmation: MaintenanceConfirmation(message: "May stop a paste from another device.", button: "Restart")
    )

    public static let restartInputMenu = MaintenanceAction(
        id: "restart-input-menu",
        title: "Restart Input Menu",
        description: "For a stuck input source menu or switcher.",
        detail: "Runs: \(ProcessRestart.inputMenu.command.text)",
        systemImage: "keyboard",
        estimatedSeconds: 5
    )

    public static let resetQuickLook = MaintenanceAction(
        id: "reset-quick-look",
        title: "Reset Quick Look",
        description: "For missing or wrong previews and thumbnails.",
        detail: "Runs: \(MaintenanceCommand.resetQuickLook.text), then \(MaintenanceCommand.clearThumbnails.text). "
            + "macOS makes the thumbnails again.",
        systemImage: "eye",
        estimatedSeconds: 3
    )

    public static let vacuumDatabases = MaintenanceAction(
        id: "vacuum-databases",
        title: "Vacuum SQLite Databases",
        description: "Shrinks Mail and Safari databases; quit them first.",
        detail: "Busy or damaged databases are skipped.",
        systemImage: "cylinder.split.1x2",
        estimatedSeconds: 20
    )

    /// Everything `docker system prune -f` deletes; the card and the confirmation must both name all of it.
    static let dockerPruneScope = "stopped containers, unused networks, dangling images and build cache"

    public static let dockerPrune = MaintenanceAction(
        id: "docker-prune",
        title: "Docker System Prune",
        description: "Deletes \(dockerPruneScope). Volumes stay.",
        detail: "Runs `docker system prune -f` only, never with --volumes. Does not delete Docker.raw.",
        systemImage: "shippingbox.and.arrow.backward",
        estimatedSeconds: 30,
        confirmation: MaintenanceConfirmation(
            message: "Deletes \(dockerPruneScope) for good. Volumes stay.",
            button: "Run",
            command: dockerCommand(MaintenanceRunner.dockerSystemPruneArguments)
        )
    )

    /// Built from the runner's argument constants so the confirmation cannot drift from what runs.
    static func dockerCommand(_ arguments: [String]) -> String {
        (["docker"] + arguments).joined(separator: " ")
    }

    /// All actions, including Docker ones; callers filter on availability.
    public static let sections: [MaintenanceSection] = [
        MaintenanceSection(title: "Fix glitches", actions: [
            restartFinder,
            restartNotificationCenter,
            restartUniversalClipboard,
            restartInputMenu,
            resetQuickLook,
        ]),
        MaintenanceSection(title: "Free up space", actions: [vacuumDatabases, dockerPrune]),
    ]

    public static let all: [MaintenanceAction] = sections.flatMap(\.actions)
}
