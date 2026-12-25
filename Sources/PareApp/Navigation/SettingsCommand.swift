import AppKit
import SwiftUI

private struct DestinationFocusKey: FocusedValueKey {
    typealias Value = Binding<AppDestination>
}

extension FocusedValues {
    /// The page shown in the front window.
    var destination: Binding<AppDestination>? {
        get { self[DestinationFocusKey.self] }
        set { self[DestinationFocusKey.self] = newValue }
    }
}

/// App menu: Settings… (⌘,) shows the Settings page of the front window.
struct SettingsCommand: Commands {
    @FocusedBinding(\.destination) private var destination

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                guard !Self.isBlockedByDialog else { return NSSound.beep() }
                destination = .settings
            }
            .keyboardShortcut(",", modifiers: .command)
            .disabled(destination == nil)
        }
    }

    /// Changing page closes the page's sheet, which may be reporting on work in progress.
    @MainActor
    private static var isBlockedByDialog: Bool {
        NSApp.modalWindow != nil || NSApp.windows.contains { $0.isSheet && $0.isVisible }
    }
}
