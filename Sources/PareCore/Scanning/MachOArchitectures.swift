import Foundation

/// CPU types of a Mach-O program, one per slice.
enum MachOArchitectures {
    struct Slice: Sendable, Equatable {
        let cpuType: UInt32
        let cpuSubtype: UInt32

        /// `arm64e` is left out: macOS does not start other makers' programs built for it.
        var isPlainARM64: Bool { cpuType == 0x0100_000C && [0, 1].contains(cpuSubtype) }
        /// `x86_64h` is left out: only some Intel CPUs run it.
        var isPlainX86: Bool { cpuType == 0x0100_0007 && cpuSubtype == 3 }
    }

    private static let executeFileType: UInt32 = 2
    private static let subtypeMask: UInt32 = 0x00FF_FFFF
    private static let maximumSlices: UInt32 = 20

    /// 64-bit `MH_EXECUTE` slices; empty for a script, a library or anything unreadable or cut short.
    static func executableSlices(atPath path: String) -> [Slice] {
        guard let handle = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? handle.close() }
        func words(_ count: Int, at offset: UInt64) -> [UInt32]? {
            guard (try? handle.seek(toOffset: offset)) != nil,
                  let data = try? handle.read(upToCount: count * 4), data.count == count * 4 else { return nil }
            let bytes = [UInt8](data)
            return stride(from: 0, to: bytes.count, by: 4).map { start in
                bytes[start..<start + 4].reduce(0) { $0 << 8 | UInt32($1) }
            }
        }
        guard let head = words(2, at: 0) else { return [] }
        guard head[0] == 0xCAFE_BABE || head[0] == 0xCAFE_BABF else { return words(4, at: 0).flatMap(slice).map { [$0] } ?? [] }
        guard (1...maximumSlices).contains(head[1]) else { return [] }
        let isWide = head[0] == 0xCAFE_BABF
        let entryWords = isWide ? 8 : 5
        guard let table = words(Int(head[1]) * entryWords, at: 8) else { return [] }
        return stride(from: 0, to: table.count, by: entryWords).compactMap { entry in
            let offset = isWide ? UInt64(table[entry + 2]) << 32 | UInt64(table[entry + 3]) : UInt64(table[entry + 2])
            return words(4, at: offset).flatMap(slice)
        }
    }

    /// The slice's own header decides, not the fat table that points at it.
    private static func slice(_ header: [UInt32]) -> Slice? {
        guard header[0] == 0xCFFA_EDFE, header[3].byteSwapped == executeFileType else { return nil }
        return Slice(cpuType: header[1].byteSwapped, cpuSubtype: header[2].byteSwapped & subtypeMask)
    }
}
