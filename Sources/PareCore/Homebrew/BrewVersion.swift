import Foundation

/// The release number in `brew --version`; commits after a release count as that release.
struct BrewVersion: Equatable, Comparable {
    /// Before this release, a failed install deleted the app it had adopted.
    static let firstWithSafeAdopt = BrewVersion(parts: [7, 0, 13])

    private static let name = "Homebrew "
    private let parts: [Int]

    private init(parts: [Int]) { self.parts = parts }

    /// Nil for any other answer, like the `>=4.3.0` of a Homebrew without its git history.
    init?(output: String) {
        guard output.hasPrefix(Self.name) else { return nil }
        let release = output.dropFirst(Self.name.count).prefix { $0.isNumber || $0 == "." }
        let parts = release.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, !parts.contains(nil) else { return nil }
        self.init(parts: parts.compactMap { $0 })
    }

    static func < (left: BrewVersion, right: BrewVersion) -> Bool { left.parts.lexicographicallyPrecedes(right.parts) }
}
