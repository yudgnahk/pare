import SwiftUI
import PareCore

/// Names the packages and commands before Homebrew upgrades or adopts; an uninstall asks on its task screen.
struct HomebrewConfirmationSheet: View {
    @Environment(\.pareDisplayScale) private var scale
    let pending: HomebrewManagerViewModel.PendingConfirmation
    /// The task in Progress this confirmation has to wait for.
    var busyLabel: String? = nil
    let onCancel: () -> Void
    let onConfirm: () -> Void

    private var selectedCount: Int {
        pending.candidates.isEmpty ? pending.names.count : pending.candidates.count
    }

    private var namesPreview: String {
        let preview = pending.names.prefix(5).joined(separator: ", ")
        let remainder = pending.names.count - min(pending.names.count, 5)
        return remainder > 0 ? "\(preview), and \(remainder) more" : preview
    }

    private var factLines: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(pending.facts, id: \.self) { Text($0) }
            ForEach(pending.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(AppTheme.warning)
            }
        }
        .font(scale.font(13))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var affected: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Affected")
                .font(scale.font(12, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
            Text(namesPreview)
                .font(scale.font(12, design: .monospaced))
                .textSelection(.enabled)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.shield.fill")
                    .font(scale.font(26, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(pending.action.title)
                        .font(scale.font(18, weight: .semibold))
                    Text("\(selectedCount) selected")
                        .font(scale.font(13))
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !pending.facts.isEmpty || !pending.warnings.isEmpty { factLines }

                    if pending.candidates.isEmpty {
                        affected
                    } else {
                        AdoptCheckList(pending: pending)
                    }

                    if !pending.commands.isEmpty { BrewCommandBlock(commands: pending.commands) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)

            HStack {
                if let busyLabel { TaskWaitingNote(runningTask: busyLabel) }
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(pending.action.title, action: onConfirm)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!pending.canConfirm || busyLabel != nil)
            }
        }
        .padding(24)
        .frame(minWidth: AppTheme.Sheet.narrowWidth, idealWidth: AppTheme.Sheet.standardWidth, maxWidth: AppTheme.Sheet.standardWidth)
        .frame(minHeight: 340, idealHeight: AppTheme.Sheet.standardHeight, maxHeight: 560)
        .background(.regularMaterial)
    }
}
