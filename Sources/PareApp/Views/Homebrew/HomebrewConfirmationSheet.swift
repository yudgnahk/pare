import SwiftUI
import PareCore

/// Names the packages and commands before Homebrew changes anything.
struct HomebrewConfirmationSheet: View {
    @Environment(\.pareDisplayScale) private var scale
    let pending: HomebrewManagerViewModel.PendingConfirmation
    /// The task in Progress this confirmation has to wait for.
    var busyLabel: String? = nil
    let onCancel: () -> Void
    let onConfirm: () -> Void

    private var isDestructive: Bool {
        pending.action == .uninstallFormulae || pending.action == .uninstallCasks
    }

    private var selectedCount: Int {
        pending.candidates.isEmpty ? pending.names.count : pending.candidates.count
    }

    private var namesPreview: String {
        let preview = pending.names.prefix(5).joined(separator: ", ")
        let remainder = pending.names.count - min(pending.names.count, 5)
        return remainder > 0 ? "\(preview), and \(remainder) more" : preview
    }

    private static let maxVisibleCommands = 5

    private var commandLines: [String] {
        BrewBulkPlanning.commandPreviewLines(commands: pending.commands, maxVisible: Self.maxVisibleCommands)
    }

    /// Only when the lines below don't show every command.
    private var patternSummary: String? {
        guard pending.commands.count > Self.maxVisibleCommands else { return nil }
        return BrewBulkPlanning.commandPatternSummary(commands: pending.commands)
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

    private var commandPreview: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(pending.commands.count > 1 ? "Homebrew commands" : "Homebrew command")
                .font(scale.font(12, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
            if let patternSummary {
                Text(patternSummary)
                    .font(scale.font(12))
                    .foregroundStyle(AppTheme.textSecondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(commandLines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(scale.font(12, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: isDestructive ? "exclamationmark.triangle.fill" : "checkmark.shield.fill")
                    .font(scale.font(26, weight: .semibold))
                    .foregroundStyle(isDestructive ? AppTheme.warning : AppTheme.accent)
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

                    if !pending.commands.isEmpty { commandPreview }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)

            HStack {
                if let busyLabel { TaskWaitingNote(runningTask: busyLabel) }
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                if isDestructive {
                    Button(pending.action.title, role: .destructive, action: onConfirm)
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.warning)
                        .disabled(busyLabel != nil)
                } else {
                    Button(pending.action.title, action: onConfirm)
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                        .disabled(!pending.canConfirm || busyLabel != nil)
                }
            }
        }
        .padding(24)
        .frame(minWidth: AppTheme.Sheet.narrowWidth, idealWidth: AppTheme.Sheet.standardWidth, maxWidth: AppTheme.Sheet.standardWidth)
        .frame(minHeight: 340, idealHeight: AppTheme.Sheet.standardHeight, maxHeight: 560)
        .background(.regularMaterial)
    }
}
