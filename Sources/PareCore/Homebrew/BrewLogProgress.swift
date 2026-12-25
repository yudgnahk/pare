import Foundation

/// Reads from brew's output which package it works on; a hint for the spinner, never a result.
public enum BrewLogProgress {
    private static let marker = "==> Upgrading "

    /// The target a `==> Upgrading <name>` line names, or nil; "==> Upgrading 2 outdated packages:" names none.
    public static func activeTarget(in line: String, among targets: [BrewTarget]) -> BrewTarget? {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix(marker) else { return nil }
        let words = text.dropFirst(marker.count).split(separator: " ")
        guard words.count == 1, let word = words.first else { return nil }
        // Homebrew can print the tap in front: `homebrew/cask/tidepool`.
        let name = word.split(separator: "/").last.map(String.init) ?? String(word)
        return targets.first { $0.token == name }
    }
}
