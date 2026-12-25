import Foundation

/// Where `lsof` lives, how long a listing may take, and how its `-F` output is read.
enum Lsof {
    static let executablePath = "/usr/sbin/lsof"
    /// A full listing takes about a second; past this it counts as unavailable.
    static let timeoutSeconds: TimeInterval = 10

    /// One output line: a one-letter tag and its value, still escaped.
    struct Field {
        let tag: Character
        let value: Substring
    }

    /// The fields in the order `lsof` printed them. Any text yields some: check it is a listing before trusting "none open".
    static func fields(in output: String) -> some Sequence<Field> {
        output.split(whereSeparator: \.isNewline).lazy.compactMap { line in
            line.first.map { Field(tag: $0, value: line.dropFirst()) }
        }
    }
}

/// Decoding shared by every `lsof -F` parser, so path keys match the paths findings use.
enum LsofFieldName {
    /// Without a UTF-8 locale (an app launched from Finder) lsof prints non-ASCII bytes as `\xNN`
    /// and a backslash as `\\`. Undecodable input is returned unchanged.
    static func unescaped(_ value: String) -> String {
        guard value.contains("\\") else { return value }
        let simple: [UInt8: UInt8] = [
            UInt8(ascii: "\\"): UInt8(ascii: "\\"), UInt8(ascii: "n"): 0x0A, UInt8(ascii: "t"): 0x09,
            UInt8(ascii: "r"): 0x0D, UInt8(ascii: "b"): 0x08, UInt8(ascii: "f"): 0x0C,
        ]
        let input = Array(value.utf8)
        var bytes: [UInt8] = []
        var index = 0
        while index < input.count {
            let byte = input[index]
            guard byte == UInt8(ascii: "\\"), index + 1 < input.count else {
                bytes.append(byte)
                index += 1
                continue
            }
            let next = input[index + 1]
            if next == UInt8(ascii: "x"), index + 3 < input.count,
               let hex = UInt8(String(decoding: input[(index + 2)...(index + 3)], as: UTF8.self), radix: 16) {
                bytes.append(hex)
                index += 4
            } else if let mapped = simple[next] {
                bytes.append(mapped)
                index += 2
            } else {
                bytes.append(byte)
                index += 1
            }
        }
        return String(bytes: bytes, encoding: .utf8) ?? value
    }
}
