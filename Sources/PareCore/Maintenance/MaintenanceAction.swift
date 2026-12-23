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

/// Static catalog of all available maintenance actions.
/// Docker actions (ids prefixed `docker-`) are hidden unless a local-socket Docker daemon answers.
/// No `docker builder prune`: a `builder` alias in config.json reroutes it to any plugin.
/// No Launch Services rebuild: it drops VPN tunnels and forces a Spotlight reindex.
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

    public static let vacuumDatabases = MaintenanceAction(
        id: "vacuum-databases",
        title: "Vacuum SQLite Databases",
        description: "Shrinks Mail and Safari databases; quit them first.",
        detail: "Busy or damaged databases are skipped.",
        systemImage: "cylinder.split.1x2",
        estimatedSeconds: 20
    )

    public static let dockerPrune = MaintenanceAction(
        id: "docker-prune",
        title: "Docker System Prune",
        description: "Removes stopped containers and dangling images; volumes stay.",
        detail: "Runs `docker system prune -f` only: stopped containers, unused networks, dangling images, and dangling build cache. Never uses --volumes — named volumes and database data are left intact. Does not delete Docker.raw.",
        systemImage: "shippingbox.and.arrow.backward",
        estimatedSeconds: 30,
        confirmation: MaintenanceConfirmation(
            message: "Deleted items skip the Trash and can't be restored.",
            button: "Run",
            command: dockerCommand(MaintenanceRunner.dockerSystemPruneArguments)
        )
    )

    /// Built from the runner's argument constants so the confirmation cannot drift from what runs.
    static func dockerCommand(_ arguments: [String]) -> String {
        (["docker"] + arguments).joined(separator: " ")
    }

    /// All actions, including Docker ones; callers filter on availability.
    public static let all: [MaintenanceAction] = [
        restartFinder,
        vacuumDatabases,
        dockerPrune,
    ]
}
