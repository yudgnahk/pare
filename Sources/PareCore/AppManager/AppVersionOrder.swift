import Foundation

/// Orders versions the way Sparkle does, so `1.5` is newer than `1.5b3` and `1.10` than `1.9`.
enum AppVersionOrder {
    private enum Part: Equatable {
        case number(Int)
        case text(String)
    }

    static func isNewer(_ candidate: String, than installed: String) -> Bool {
        compare(candidate, installed) == .orderedDescending
    }

    static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let (left, right) = (parts(of: a), parts(of: b))
        for index in 0..<max(left.count, right.count) {
            let result = compare(index < left.count ? left[index] : nil, index < right.count ? right[index] : nil)
            if result != .orderedSame { return result }
        }
        return .orderedSame
    }

    /// A missing part counts as 0 beside a number and as the finished release beside a text such as `beta`.
    private static func compare(_ a: Part?, _ b: Part?) -> ComparisonResult {
        switch (a, b) {
        case (nil, nil): return .orderedSame
        case (.text(let x)?, .text(let y)?): return x.compare(y)
        case (.text?, _): return .orderedAscending
        case (_, .text?): return .orderedDescending
        default: return compare(number(a), number(b))
        }
    }

    private static func number(_ part: Part?) -> Int {
        if case .number(let value)? = part { return value }
        return 0
    }

    private static func compare(_ a: Int, _ b: Int) -> ComparisonResult {
        a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
    }

    private static func parts(of version: String) -> [Part] {
        var runs: [(isNumber: Bool, text: String)] = []
        var continues = false
        for character in version.lowercased() {
            guard character.isASCII, character.isNumber || character.isLetter else { continues = false; continue }
            if continues, let last = runs.last, last.isNumber == character.isNumber {
                runs[runs.count - 1].text.append(character)
            } else {
                runs.append((character.isNumber, String(character)))
            }
            continues = true
        }
        return runs.map { $0.isNumber ? .number(Int($0.text) ?? .max) : .text($0.text) }
    }
}
