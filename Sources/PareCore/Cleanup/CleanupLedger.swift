import Foundation

/// Space moved to Trash and space deleted permanently across cleanup history, as user-facing text.
public struct CleanupLedger: Sendable, Equatable {
    public let thisMonthBytes: Int64
    public let allTimeBytes: Int64
    public let permanentThisMonthBytes: Int64
    public let permanentAllTimeBytes: Int64
    public let cleanupCount: Int

    public static let helpText = "Item sizes at cleanup time. Restored items still count; space returns once the Trash is emptied."

    public init(transactions: [CleanupTransaction], now: Date, calendar: Calendar = .current) {
        let counted = transactions.filter { !$0.isDryRun && !$0.items.isEmpty }
        let thisMonth = counted.filter { calendar.isDate($0.timestamp, equalTo: now, toGranularity: .month) }
        self.allTimeBytes = counted.reduce(0) { $0 + $1.trashedBytes }
        self.thisMonthBytes = thisMonth.reduce(0) { $0 + $1.trashedBytes }
        self.permanentAllTimeBytes = counted.reduce(0) { $0 + $1.permanentlyDeletedBytes }
        self.permanentThisMonthBytes = thisMonth.reduce(0) { $0 + $1.permanentlyDeletedBytes }
        self.cleanupCount = counted.count
    }

    /// Nil until some cleanup actually moved bytes to the Trash.
    public var text: String? {
        Self.line("Moved to Trash", thisMonth: thisMonthBytes, allTime: allTimeBytes)
    }

    /// Nil until some cleanup deleted bytes permanently.
    public var permanentText: String? {
        Self.line("Deleted permanently", thisMonth: permanentThisMonthBytes, allTime: permanentAllTimeBytes)
    }

    private static func line(_ label: String, thisMonth: Int64, allTime: Int64) -> String? {
        guard allTime > 0 else { return nil }
        return "\(label): \(thisMonth > 0 ? format(thisMonth) : "nothing") this month · \(format(allTime)) in total"
    }

    private static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
