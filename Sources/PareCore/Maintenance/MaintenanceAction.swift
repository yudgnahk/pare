import Foundation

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
    /// Exact command shown in a confirmation before running; nil runs without asking.
    public let confirmationCommand: String?

    public init(
        id: String,
        title: String,
        description: String,
        detail: String? = nil,
        systemImage: String,
        estimatedSeconds: Int,
        requiresSudo: Bool = false,
        confirmationCommand: String? = nil
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.detail = detail
        self.systemImage = systemImage
        self.estimatedSeconds = estimatedSeconds
        self.requiresSudo = requiresSudo
        self.confirmationCommand = confirmationCommand
    }

    public var isDocker: Bool { id.hasPrefix("docker-") }
}

/// Static catalog of all available maintenance actions.
/// Docker actions (ids prefixed `docker-`) are hidden by the ViewModel when Docker is not running.
/// No Launch Services rebuild: it drops VPN tunnels and forces a Spotlight reindex.
public enum MaintenanceCatalog {
    public static let flushDNS = MaintenanceAction(
        id: "flush-dns",
        title: "Flush DNS Cache",
        description: "Clears the directory service cache.",
        detail: "Clears the per-user lookup cache. The system resolver needs admin rights and is untouched.",
        systemImage: "network.badge.shield.half.filled",
        estimatedSeconds: 2
    )

    public static let restartFinder = MaintenanceAction(
        id: "restart-finder",
        title: "Restart Finder",
        description: "Fixes frozen icons and sidebar glitches.",
        detail: "Kills and relaunches Finder.",
        systemImage: "macwindow.badge.plus",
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

    public static let dockerPrune = MaintenanceAction(
        id: "docker-prune",
        title: "Docker System Prune",
        description: "Removes stopped containers and dangling images; volumes stay.",
        detail: "Runs `docker system prune -f` only: stopped containers, unused networks, dangling images, and dangling build cache. Never uses --volumes — named volumes and database data are left intact. Does not delete Docker.raw.",
        systemImage: "shippingbox.and.arrow.backward",
        estimatedSeconds: 30,
        confirmationCommand: dockerCommand(MaintenanceRunner.dockerSystemPruneArguments)
    )

    /// Prefer this for routine reclaim: build cache older than 7 days only.
    public static let dockerBuilderPrune7d = MaintenanceAction(
        id: "docker-builder-prune-7d",
        title: "Docker Build Cache (>7 days)",
        description: "Removes build cache older than 7 days.",
        detail: "Runs `docker builder prune -f --filter until=168h`. Never touches volumes or Docker.raw.",
        systemImage: "cube.transparent",
        estimatedSeconds: 45,
        confirmationCommand: dockerCommand(MaintenanceRunner.dockerBuilderPruneArguments(untilHours: 168))
    )

    /// Aggressive option when the disk is critically low.
    public static let dockerBuilderPrune1d = MaintenanceAction(
        id: "docker-builder-prune-1d",
        title: "Docker Build Cache (>1 day, low space)",
        description: "Keeps only the last day of build cache.",
        detail: "Runs `docker builder prune -f --filter until=24h`. Never uses --volumes.",
        systemImage: "exclamationmark.triangle",
        estimatedSeconds: 60,
        confirmationCommand: dockerCommand(MaintenanceRunner.dockerBuilderPruneArguments(untilHours: 24))
    )

    /// Built from the runner's argument constants so the confirmation cannot drift from what runs.
    static func dockerCommand(_ arguments: [String]) -> String {
        (["docker"] + arguments).joined(separator: " ")
    }

    /// All actions, including Docker ones; callers filter on availability.
    public static let all: [MaintenanceAction] = [
        flushDNS,
        restartFinder,
        vacuumDatabases,
        dockerPrune,
        dockerBuilderPrune7d,
        dockerBuilderPrune1d,
    ]
}
