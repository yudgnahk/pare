import SwiftUI

/// Tick box of a Homebrew list row.
struct SelectionControl: View {
    let isSelected: Bool
    var isEnabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                .foregroundStyle(
                    !isEnabled
                        ? AppTheme.textSecondary.opacity(0.3)
                        : (isSelected ? AppTheme.accent : AppTheme.textSecondary.opacity(0.65))
                )
        }
        .buttonStyle(.borderless)
        .disabled(!isEnabled)
        .accessibilityLabel("Select row")
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .help(
            !isEnabled
                ? "Pinned packages cannot be selected for upgrade"
                : (isSelected ? "Deselect" : "Select")
        )
    }
}
