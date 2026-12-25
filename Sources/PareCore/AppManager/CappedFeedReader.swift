import Foundation

/// Reads a feed no further than a byte limit.
enum CappedFeedReader {
    /// Nil when the stream holds more than `limit` bytes; what follows is never pulled.
    static func read<Bytes: AsyncSequence>(_ bytes: Bytes, limit: Int) async throws -> Data? where Bytes.Element == UInt8 {
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { return nil }
            data.append(byte)
        }
        return data
    }
}
