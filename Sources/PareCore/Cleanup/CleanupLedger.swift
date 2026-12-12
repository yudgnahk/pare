import Foundation

/// Space moved to Trash across cleanup history, this month and in total, as user-facing text.
public struct CleanupLedger: Sendable, Equatable {
    public let thisMonthBytes: Int64
    public let allTimeBytes: Int64
    public let cleanupCount: Int

    public static let helpText = "Item sizes at cleanup time. Restored items still count; space returns once the Trash is emptied."

    public init(transactions: [CleanupTransaction], now: Date, calendar: Calendar = .current) {
        let counted = transactions.filter { !$0.isDryRun && !$0.items.isEmpty }
        self.allTimeBytes = counted.reduce(0) { $0 + $1.totalBytesFreed }
        self.thisMonthBytes = counted
            .filter { calendar.isDate($0.timestamp, equalTo: now, toGranularity: .month) }
            .reduce(0) { $0 + $1.totalBytesFreed }
        self.cleanupCount = counted.count
    }

    /// Nil until some cleanup actually moved bytes.
    public var text: String? {
        guard allTimeBytes > 0 else { return nil }
        let month = thisMonthBytes > 0 ? Self.format(thisMonthBytes) : "nothing"
        return "Moved to Trash: \(month) this month · \(Self.format(allTimeBytes)) in total"
    }

    private static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
