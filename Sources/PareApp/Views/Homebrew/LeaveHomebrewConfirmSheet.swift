import PareCore
import SwiftUI

struct LeaveHomebrewConfirmSheet: View {
    @Environment(\.pareDisplayScale) private var scale
    let cask: BrewCask
    @Binding var quitsApp: Bool
    /// The task in Progress this confirmation has to wait for.
    var busyLabel: String? = nil
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "link.badge.minus")
                    .font(scale.font(28, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Leave Homebrew")
                        .font(scale.font(18, weight: .semibold))
                    Text(cask.token)
                        .font(scale.font(13, design: .monospaced))
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                bullet("Keeps the app and its data.")
                bullet("Homebrew stops upgrading it.")
                if let sideEffect = Self.sideEffect(of: cask) { bullet(sideEffect) }
            }

            Toggle("Quit the app if it is running", isOn: $quitsApp)
                .toggleStyle(.checkbox)
                .font(scale.font(13))

            HStack {
                if let busyLabel { TaskWaitingNote(runningTask: busyLabel) }
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                // No default-key shortcut: with the box ticked, Return must not quit an app.
                Button("Leave Homebrew", action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .disabled(busyLabel != nil)
            }
        }
        .padding(24)
        .frame(minWidth: 400, idealWidth: AppTheme.Sheet.narrowWidth, maxWidth: AppTheme.Sheet.narrowWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial)
    }

    /// Leaving runs `brew uninstall`, which also follows the cask's own steps; nil when it has none.
    nonisolated static func sideEffect(of cask: BrewCask) -> String? {
        let removesItems = cask.removesLaunchItems || cask.removesLoginItems
        switch (!cask.closedAppIDs.isEmpty, removesItems) {
        case (true, true): return "Homebrew may quit open apps, and removes background items."
        case (true, false): return "Homebrew may quit open apps."
        case (false, true): return "Homebrew removes the app's background items."
        case (false, false): return nil
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("•")
                .foregroundStyle(AppTheme.accent)
            Text(text)
                .font(scale.font(13))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
