import Foundation

/// Reads a child's pipe line by line on its own thread.
///
/// `FileHandle.bytes` reads every handle in the process on one shared actor, so a silent pipe holds up all others.
enum PipeLineReader {
    private static let chunkSize = 16 * 1024

    /// Calls `onLine` for each line until the pipe closes.
    static func readLines(from pipe: Pipe, onLine: @escaping @Sendable (String) -> Void) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let thread = Thread {
                readUntilClosed(pipe.fileHandleForReading, onLine: onLine)
                continuation.resume()
            }
            thread.name = "Pare pipe reader"
            thread.start()
        }
    }

    private static func readUntilClosed(_ handle: FileHandle, onLine: (String) -> Void) {
        var splitter = LineSplitter()
        var chunk = [UInt8](repeating: 0, count: chunkSize)
        while true {
            let count = read(handle.fileDescriptor, &chunk, chunk.count)
            if count > 0 {
                splitter.append(chunk[..<count]).forEach(onLine)
            } else if count == 0 || errno != EINTR {
                break
            }
        }
        splitter.finish().map(onLine)
    }
}

/// Splits bytes into lines at LF or CR and drops empty ones, so a character cut between two reads stays whole.
struct LineSplitter {
    private var pending: [UInt8] = []

    mutating func append(_ bytes: ArraySlice<UInt8>) -> [String] {
        var lines: [String] = []
        for byte in bytes {
            if byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") {
                if let line = finish() { lines.append(line) }
            } else {
                pending.append(byte)
            }
        }
        return lines
    }

    /// The text after the last line break, if any.
    mutating func finish() -> String? {
        guard !pending.isEmpty else { return nil }
        defer { pending.removeAll(keepingCapacity: true) }
        return String(decoding: pending, as: UTF8.self)
    }
}
