import Foundation

/// The last few minutes of memory, CPU and swap readings, kept in memory only.
public struct VitalsHistory: Sendable, Equatable {
    public struct Point: Sendable, Equatable {
        public let memoryUsedBytes: UInt64?
        public let cpuPercent: Double?
        public let swapUsedBytes: UInt64?
    }

    public static let capacity = 60
    /// A longer gap means the tab was left, and a line across it would be a guess.
    static let maxGapNanos = SystemVitalsMonitor.maxBaselineAgeNanos

    public private(set) var points: [Point] = []
    private var lastNanos: UInt64?

    public init() {}

    public func appending(_ reading: SystemVitalsReading, atNanos nanos: UInt64) -> VitalsHistory {
        var next = self
        if let lastNanos, nanos &- lastNanos > Self.maxGapNanos { next.points = [] }
        next.points.append(Point(
            memoryUsedBytes: reading.memoryUsedBytes,
            cpuPercent: reading.cpuPercent,
            swapUsedBytes: reading.swapUsedBytes
        ))
        next.points = Array(next.points.suffix(Self.capacity))
        next.lastNanos = nanos
        return next
    }
}
