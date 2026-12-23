import SwiftUI

extension AppDestination {
    static let shortcutCount = 7

    /// "1"…"7" in sidebar order; Settings has ⌘, in the app menu instead.
    var shortcutDigit: Character? {
        guard let index = Self.allCases.firstIndex(of: self), index < Self.shortcutCount else { return nil }
        return Character(String(index + 1))
    }

    /// Sidebar tooltip, e.g. "Smart Scan (⌘1)".
    var sidebarHelp: String {
        "\(title) (⌘\(shortcutDigit.map(String.init) ?? ","))"
    }
}

/// Invisible ⌘1–⌘7 buttons, as `TextZoomKeyMonitor` does for ⌘=.
struct DestinationShortcuts: View {
    @Binding var selection: AppDestination

    var body: some View {
        ZStack {
            ForEach(AppDestination.allCases) { destination in
                if let digit = destination.shortcutDigit {
                    Button("") { selection = destination }
                        .keyboardShortcut(KeyEquivalent(digit), modifiers: .command)
                }
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}
