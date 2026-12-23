import Foundation

/// A cleanup's estimated reclaim next to what the disk actually gained, as user-facing text.
public struct ReclaimSummary: Sendable, Equatable {
    public let estimatedBytes: Int64
    /// Free-space delta measured around the cleanup; nil when it was not measured (dry run, old record).
    public let measuredBytes: Int64?
    /// The part of the estimate that went to the Trash; the rest was deleted permanently.
    public let trashedBytes: Int64

    /// Below this share of the estimate, the space most likely still sits in the Trash on the same disk.
    public static let trashHintRatio = 0.5
    /// Free space drifts by megabytes a minute on an idle Mac; a smaller change is not the cleanup's doing.
    public static let noiseFloorBytes: Int64 = 50 * 1024 * 1024

    /// `trashedBytes` defaults to the whole estimate.
    public init(estimatedBytes: Int64, measuredBytes: Int64?, trashedBytes: Int64? = nil) {
        self.estimatedBytes = estimatedBytes
        self.measuredBytes = measuredBytes
        self.trashedBytes = trashedBytes ?? estimatedBytes
    }

    public init(transaction: CleanupTransaction) {
        self.init(
            estimatedBytes: transaction.totalBytesFreed,
            measuredBytes: transaction.measuredBytesFreed,
            trashedBytes: transaction.trashedBytes
        )
    }

    public var text: String {
        let estimate = "Estimated \(Self.format(estimatedBytes))"
        guard let measured = significantMeasuredBytes else { return estimate }
        if measured > 0 { return estimate + " · Disk actually gained \(Self.format(measured))" }
        if measured == 0 { return estimate + " · Disk actually gained nothing" }
        return estimate + " · Disk actually gained nothing (free space fell by \(Self.format(-measured)))"
    }

    public var trashHint: String? {
        guard let measured = significantMeasuredBytes, trashedBytes > 0 else { return nil }
        let permanentBytes = estimatedBytes - trashedBytes
        // Beside a permanent delete, a small trashed part is lost in the measurement noise.
        guard permanentBytes == 0 || trashedBytes >= Self.noiseFloorBytes,
              Double(measured - permanentBytes) < Double(trashedBytes) * Self.trashHintRatio else { return nil }
        return "Empty the Trash to free the space."
    }

    /// Nil when the reading is inside the drift noise and the estimate is too small to tell it apart from it.
    private var significantMeasuredBytes: Int64? {
        guard let measured = measuredBytes else { return nil }
        guard abs(measured) < Self.noiseFloorBytes else { return measured }
        return estimatedBytes >= 2 * Self.noiseFloorBytes ? 0 : nil
    }

    private static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
