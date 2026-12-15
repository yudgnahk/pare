import Foundation

/// Runs one read-only docker command; nil when docker is unconfirmed, fails, times out or prints nothing.
public protocol DockerCommandRunning: Sendable {
    func isConfirmed() async -> Bool
    func output(_ arguments: [String]) async -> String?
}

/// Production runner: the docker confirmed in Settings, pinned to the local context like Maintenance's Docker actions.
public struct ConfirmedDockerCommandRunner: DockerCommandRunning {
    public static let timeoutSeconds: TimeInterval = 15
    private let registry: ConfirmedToolRegistry
    private let maintenance: MaintenanceRunner

    public init(
        registry: ConfirmedToolRegistry = .shared,
        boundedRunner: any BoundedCommandRunning = ToolCommandRunner(timeoutSeconds: Self.timeoutSeconds)
    ) {
        self.registry = registry
        maintenance = MaintenanceRunner(toolRegistry: registry, boundedRunner: boundedRunner)
    }

    public func isConfirmed() async -> Bool {
        await registry.launchURL(for: .docker) != nil
    }

    public func output(_ arguments: [String]) async -> String? {
        await maintenance.localDockerOutput(arguments)
    }
}

/// What Docker stores, read without changing anything (roadmap Phase 10.1).
public struct DockerStorageReport: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        /// No confirmed docker: not installed, or not confirmed in Settings.
        case unavailable
        /// docker answered nothing to `version`: daemon stopped, starting or too slow, or the context is not local.
        case daemonStopped
        case ready
    }

    public struct Category: Sendable, Equatable {
        public let type: String
        public let totalCount: Int?
        public let activeCount: Int?
        public let sizeBytes: Int64?
        public let reclaimableBytes: Int64?
    }

    public struct Volume: Sendable, Equatable {
        public let name: String
        public let sizeBytes: Int64?
        public let driver: String?
        public let labels: [String: String]
        public let composeProject: String?
        public let attachedContainers: [String]
        public let isAnonymous: Bool
        public let purpose: String
    }

    public let state: State
    /// Space `Docker.raw` takes on disk (allocated, not its sparse logical size); nil when absent.
    public let rawAllocatedBytes: Int64?
    public let categories: [Category]
    public let volumes: [Volume]

    /// Sum of the sizes Docker reports for images, containers, volumes and build cache.
    public var managedBytes: Int64? {
        let sizes = categories.compactMap(\.sizeBytes)
        return sizes.isEmpty ? nil : sizes.reduce(0, +)
    }

    public var reclaimableBytes: Int64? {
        let sizes = categories.compactMap(\.reclaimableBytes)
        return sizes.isEmpty ? nil : sizes.reduce(0, +)
    }
}

/// Reads Docker's storage with `version`, `system df`, `system df -v` and `ps -a`; never prunes, removes or starts anything.
public actor DockerStorageInventory {
    public static let rawDiskRelativePath = "Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"

    private let runner: any DockerCommandRunning
    private let homeDirectory: URL

    public init(
        runner: any DockerCommandRunning = ConfirmedDockerCommandRunner(),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.runner = runner
        self.homeDirectory = homeDirectory
    }

    /// Every command this inventory may run; tests assert none of them changes Docker state.
    public static let commands: [[String]] = [
        MaintenanceRunner.dockerVersionArguments,
        ["system", "df", "--format", "{{json .}}"],
        ["system", "df", "-v", "--format", "{{json .}}"],
        ["ps", "-a", "--no-trunc", "--format", "{{json .}}"],
    ]

    public func report() async -> DockerStorageReport {
        let raw = Self.allocatedBytes(at: homeDirectory.appending(path: Self.rawDiskRelativePath))
        guard await runner.isConfirmed() else {
            return DockerStorageReport(state: .unavailable, rawAllocatedBytes: raw, categories: [], volumes: [])
        }
        guard let version = await runner.output(Self.commands[0]), !version.isEmpty else {
            return DockerStorageReport(state: .daemonStopped, rawAllocatedBytes: raw, categories: [], volumes: [])
        }
        let categories = Self.parseCategories(await runner.output(Self.commands[1]) ?? "")
        let containers = Self.parseContainers(await runner.output(Self.commands[3]) ?? "")
        let volumes = Self.parseVolumes(await runner.output(Self.commands[2]) ?? "", containers: containers)
        return DockerStorageReport(state: .ready, rawAllocatedBytes: raw, categories: categories, volumes: volumes)
    }

    // MARK: - Parsing (odd lines are skipped, never fatal)

    static func parseCategories(_ output: String) -> [DockerStorageReport.Category] {
        jsonLines(output).compactMap { object in
            guard let type = object["Type"] as? String else { return nil }
            return DockerStorageReport.Category(
                type: type,
                totalCount: int(object["TotalCount"]),
                activeCount: int(object["Active"]),
                sizeBytes: (object["Size"] as? String).flatMap(DockerSizeParser.bytes),
                reclaimableBytes: (object["Reclaimable"] as? String).flatMap(DockerSizeParser.bytes)
            )
        }
    }

    struct ContainerInfo: Equatable {
        let name: String
        let mounts: [String]
        let composeProject: String?
    }

    static func parseContainers(_ output: String) -> [ContainerInfo] {
        jsonLines(output).compactMap { object in
            guard let names = object["Names"] as? String else { return nil }
            let mounts = (object["Mounts"] as? String ?? "").split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return ContainerInfo(name: names, mounts: mounts, composeProject: labels(object["Labels"])["com.docker.compose.project"])
        }
    }

    static func parseVolumes(_ output: String, containers: [ContainerInfo]) -> [DockerStorageReport.Volume] {
        guard let object = jsonLines(output).first, let volumes = object["Volumes"] as? [[String: Any]] else { return [] }
        return volumes.compactMap { volume in
            guard let name = volume["Name"] as? String, !name.isEmpty else { return nil }
            let labels = labels(volume["Labels"])
            let attached = containers.filter { $0.mounts.contains { mountMatches($0, volume: name) } }.map(\.name)
            let anonymous = isAnonymousName(name)
            return DockerStorageReport.Volume(
                name: name,
                sizeBytes: (volume["Size"] as? String).flatMap(DockerSizeParser.bytes),
                driver: volume["Driver"] as? String,
                labels: labels,
                composeProject: labels["com.docker.compose.project"],
                attachedContainers: attached.sorted(),
                isAnonymous: anonymous,
                purpose: purpose(name: name, labels: labels, anonymous: anonymous)
            )
        }
        .sorted { ($0.sizeBytes ?? -1, $1.name) > ($1.sizeBytes ?? -1, $0.name) }
    }

    /// `docker ps` may shorten a long mount name with "…".
    static func mountMatches(_ mount: String, volume: String) -> Bool {
        if mount == volume { return true }
        let stem = mount.hasSuffix("…") ? String(mount.dropLast()) : mount.hasSuffix("...") ? String(mount.dropLast(3)) : nil
        return stem.map { !$0.isEmpty && volume.hasPrefix($0) } ?? false
    }

    static func isAnonymousName(_ name: String) -> Bool {
        name.count == 64 && name.allSatisfy(\.isHexDigit)
    }

    static let purposeHints: [(needle: String, purpose: String)] = [
        ("postgres", "PostgreSQL data"), ("pgdata", "PostgreSQL data"), ("mysql", "MySQL data"), ("mariadb", "MariaDB data"),
        ("mongo", "MongoDB data"), ("redis", "Redis data"), ("arango", "ArangoDB data"), ("elastic", "Elasticsearch data"),
        ("opensearch", "OpenSearch data"), ("minio", "MinIO objects"), ("kafka", "Kafka logs"), ("clickhouse", "ClickHouse data"),
        ("rabbitmq", "RabbitMQ data"), ("grafana", "Grafana data"), ("prometheus", "Prometheus data"),
    ]

    static func purpose(name: String, labels: [String: String], anonymous: Bool) -> String {
        let haystack = ([name] + labels.map { "\($0.key)=\($0.value)" }).joined(separator: " ").lowercased()
        if let hint = purposeHints.first(where: { haystack.contains($0.needle) }) { return hint.purpose }
        return anonymous ? "Anonymous volume" : "Unknown"
    }

    /// Labels come as `k=v,k=v` text from `--format`, or as an object from newer CLIs.
    static func labels(_ value: Any?) -> [String: String] {
        if let dictionary = value as? [String: String] { return dictionary }
        guard let text = value as? String else { return [:] }
        var result: [String: String] = [:]
        for pair in text.split(separator: ",") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2, !parts[0].isEmpty { result[parts[0]] = parts[1] }
        }
        return result
    }

    static func int(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        return (value as? String).flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }

    static func jsonLines(_ output: String) -> [[String: Any]] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
        }
    }

    static func allocatedBytes(at url: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isSymbolicLinkKey]
        guard let values = try? url.resourceValues(forKeys: keys), values.isSymbolicLink != true else { return nil }
        return (values.totalFileAllocatedSize ?? values.fileAllocatedSize).map(Int64.init)
    }
}

/// Parses Docker's human sizes (`12.6GB`, `512kB`, `0B`, `1.2GB (45%)`); Docker uses powers of 1000.
public enum DockerSizeParser {
    static let multipliers: [String: Double] = [
        "B": 1, "KB": 1e3, "MB": 1e6, "GB": 1e9, "TB": 1e12, "PB": 1e15,
        "KIB": 1024, "MIB": 1_048_576, "GIB": 1_073_741_824, "TIB": 1_099_511_627_776,
    ]

    public static func bytes(_ text: String) -> Int64? {
        let token = text.split(separator: " ").first.map(String.init) ?? ""
        guard let unitStart = token.firstIndex(where: { $0.isLetter }) else { return nil }
        let number = token[..<unitStart].replacingOccurrences(of: ",", with: ".")
        guard let value = Double(number), value >= 0,
              let multiplier = multipliers[token[unitStart...].uppercased()] else { return nil }
        return Int64((value * multiplier).rounded())
    }
}
