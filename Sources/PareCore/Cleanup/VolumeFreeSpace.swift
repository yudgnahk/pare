import Foundation

public struct VolumeFreeSpace: Sendable, Equatable {
    /// What Finder reports: includes purgeable space the system frees on demand.
    public let importantUsageBytes: Int64?
    /// Space free right now, purgeable excluded.
    public let availableBytes: Int64?
    public let totalBytes: Int64?

    /// Finder's figure when known, else what is free right now, which is never more.
    public var bestKnownBytes: Int64? { importantUsageBytes ?? availableBytes }

    public init(importantUsageBytes: Int64?, availableBytes: Int64?, totalBytes: Int64? = nil) {
        self.importantUsageBytes = importantUsageBytes
        self.availableBytes = availableBytes
        self.totalBytes = totalBytes
    }
}

/// Reads a volume's free space; injectable so tests use canned readings. Nil is unknown, never "none left".
public protocol VolumeFreeSpaceProviding: Sendable {
    /// What the volume can offer, purgeable space included.
    func freeSpace(forVolumeContaining url: URL) -> VolumeFreeSpace?
    /// Bytes a process can write right now, purgeable excluded: for work that must not wait for macOS to free any.
    func bytesAvailableNow(forVolumeContaining url: URL) -> Int64?
    /// Identifies the volume holding `url`; nil when unknown.
    func volumeIdentifier(for url: URL) -> String?
}

extension VolumeFreeSpaceProviding {
    public func bytesAvailableNow(forVolumeContaining url: URL) -> Int64? {
        freeSpace(forVolumeContaining: url)?.availableBytes
    }

    public func volumeIdentifier(for url: URL) -> String? { nil }
}

public struct SystemVolumeFreeSpace: VolumeFreeSpaceProviding {
    public init() {}

    public func freeSpace(forVolumeContaining url: URL) -> VolumeFreeSpace? {
        // A fresh URL each call: resource values are cached per URL instance and would repeat the first reading.
        let fresh = URL(fileURLWithPath: url.path)
        guard let values = try? fresh.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey]
        ) else { return nil }
        return Self.reading(
            importantUsage: values.volumeAvailableCapacityForImportantUsage,
            available: values.volumeAvailableCapacity.map(Int64.init),
            total: values.volumeTotalCapacity.map(Int64.init)
        )
    }

    /// macOS answers 0 for "important usage" on any disk but the startup one; as a real 0 it would mean "disk full"
    /// and shorten how long a project there must be idle before its dependencies may go.
    static func reading(importantUsage: Int64?, available: Int64?, total: Int64?) -> VolumeFreeSpace? {
        let isUnsupported = importantUsage == 0 && (available ?? 0) > 0
        let known = isUnsupported ? nil : importantUsage
        guard known != nil || available != nil else { return nil }
        return VolumeFreeSpace(importantUsageBytes: known, availableBytes: available, totalBytes: total)
    }

    /// `statfs` free blocks available to unprivileged users.
    public func bytesAvailableNow(forVolumeContaining url: URL) -> Int64? {
        var stats = statfs()
        guard statfs(url.path, &stats) == 0 else { return nil }
        return Int64(stats.f_bavail) * Int64(stats.f_bsize)
    }

    /// The device number (`st_dev`): unique per mounted volume, unlike UUIDs some file systems lack.
    public func volumeIdentifier(for url: URL) -> String? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return String(info.st_dev)
    }
}
