import Foundation
import PareCore

/// Cleanup history as JSON, without the paths of items that stayed.
enum HistoryJSON {
    static func data(for transactions: [CleanupTransaction]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(transactions.map { $0.withoutSkipped() })
    }
}
