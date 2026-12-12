import Darwin
import Foundation

/// One APFS volume's share of its container, from `diskutil apfs list -plist`.
public struct APFSVolumeUsage: Sendable, Equatable {
    public let name: String
    public let deviceIdentifier: String
    public let roles: [String]
    public let bytesInUse: Int64

    public init(name: String, deviceIdentifier: String, roles: [String], bytesInUse: Int64) {
        self.name = name
        self.deviceIdentifier = deviceIdentifier
        self.roles = roles
        self.bytesInUse = bytesInUse
    }
}

/// The APFS container holding the startup Data volume.
public struct APFSContainerUsage: Sendable, Equatable {
    public let capacityBytes: Int64
    public let freeBytes: Int64
    public let volumes: [APFSVolumeUsage]

    public init(capacityBytes: Int64, freeBytes: Int64, volumes: [APFSVolumeUsage]) {
        self.capacityBytes = capacityBytes
        self.freeBytes = freeBytes
        self.volumes = volumes
    }

    public var usedBytes: Int64 { max(capacityBytes - freeBytes, 0) }

    /// The container in `diskutil apfs list -plist` output that holds `dataDevice` (e.g. `disk3s5`); nil on odd output.
    public static func parse(plist data: Data, dataDevice: String) -> APFSContainerUsage? {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let containers = root["Containers"] as? [[String: Any]] else { return nil }
        for container in containers {
            let volumes = (container["Volumes"] as? [[String: Any]] ?? []).compactMap { volume -> APFSVolumeUsage? in
                guard let device = volume["DeviceIdentifier"] as? String,
                      let inUse = (volume["CapacityInUse"] as? NSNumber)?.int64Value else { return nil }
                return APFSVolumeUsage(
                    name: volume["Name"] as? String ?? device,
                    deviceIdentifier: device,
                    roles: volume["Roles"] as? [String] ?? [],
                    bytesInUse: inUse
                )
            }
            guard volumes.contains(where: { $0.deviceIdentifier == dataDevice }),
                  let capacity = (container["CapacityCeiling"] as? NSNumber)?.int64Value,
                  let free = (container["CapacityFree"] as? NSNumber)?.int64Value,
                  capacity > 0, free >= 0, free <= capacity else { continue }
            return APFSContainerUsage(capacityBytes: capacity, freeBytes: free, volumes: volumes)
        }
        return nil
    }
}

/// Reads the startup container with `/usr/sbin/diskutil`; nil when the tool fails, times out or prints something odd.
public enum APFSContainerReader {
    public static let dataVolumeMountPoint = "/System/Volumes/Data"
    static let diskutil = URL(fileURLWithPath: "/usr/sbin/diskutil")

    public static func startupContainer(runner: ToolCommandRunner = ToolCommandRunner(timeoutSeconds: 5)) async -> APFSContainerUsage? {
        guard let device = deviceIdentifier(mountedAt: dataVolumeMountPoint),
              let result = await runner.run(executable: diskutil, arguments: ["apfs", "list", "-plist"], exactEnvironment: [:]),
              result.exitCode == 0 else { return nil }
        return APFSContainerUsage.parse(plist: result.stdout, dataDevice: device)
    }

    /// `/dev/disk3s5` → `disk3s5` for the volume mounted at `path`.
    static func deviceIdentifier(mountedAt path: String) -> String? {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        let device = withUnsafeBytes(of: &info.f_mntfromname) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        guard device.hasPrefix("/dev/") else { return nil }
        return String(device.dropFirst("/dev/".count))
    }
}

/// Splits a startup container's used space into what a folder walk measured, other volumes and the rest.
public enum VolumeAccounting {
    /// Where the walk started: `/` reaches the System volume, the Data mount point only the Data volume.
    public enum MeasuredRoot: Sendable {
        case systemRoot
        case dataVolume

        public init?(path: String) {
            switch URL(fileURLWithPath: path).standardizedFileURL.path {
            case "/": self = .systemRoot
            case APFSContainerReader.dataVolumeMountPoint: self = .dataVolume
            default: return nil
            }
        }
    }

    public struct Row: Sendable, Equatable, Identifiable {
        public let name: String
        public let bytes: Int64
        public let note: String
        public var id: String { name }
    }

    public struct Result: Sendable, Equatable {
        public let usedBytes: Int64
        public let measuredBytes: Int64
        /// Other volumes: sized by APFS, not walkable from here, never cleanable.
        public let systemRows: [Row]
        /// Root-only folders, local snapshots and anything else the walk could not read.
        public let unaccountedBytes: Int64
    }

    static let minimumRowBytes: Int64 = 1024 * 1024
    static let roleNames: [(role: String, name: String, note: String)] = [
        ("System", "macOS", "The sealed system volume"),
        ("Preboot", "Boot files", "Preboot volume used to start macOS"),
        ("Recovery", "Recovery", "macOS Recovery"),
        ("Update", "Update staging", "Space macOS keeps for updates"),
        ("VM", "Swap and sleep image", "Grows with memory pressure"),
    ]
    public static let unaccountedNote = "Root-only folders, Spotlight, local snapshots and other unreadable data"

    public static func reconcile(container: APFSContainerUsage, measuredBytes: Int64, root: MeasuredRoot) -> Result {
        let skipped: Set<String> = root == .systemRoot ? ["Data", "System"] : ["Data"]
        let rows = roleNames.compactMap { entry -> Row? in
            guard !skipped.contains(entry.role) else { return nil }
            let bytes = container.volumes.filter { $0.roles.contains(entry.role) }.reduce(0) { $0 + $1.bytesInUse }
            return bytes >= minimumRowBytes ? Row(name: entry.name, bytes: bytes, note: entry.note) : nil
        }
        let accounted = measuredBytes + rows.reduce(0) { $0 + $1.bytes }
        return Result(
            usedBytes: container.usedBytes,
            measuredBytes: measuredBytes,
            systemRows: rows,
            unaccountedBytes: max(container.usedBytes - accounted, 0)
        )
    }
}
