import SwiftUI

/// Fixed bottom bar: Terminal commands and warnings, then the note at the left, extras, Cancel and the primary, or Done.
struct TaskFooterBar: View {
    let phase: TaskPhase
    let footer: TaskFooterModel
    let onLeave: () -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
            ForEach(footer.commands) { command in
                TerminalCommandRow(title: command.title, commands: command.commands, horizontalPadding: 0)
            }
            ForEach(footer.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(scale.caption)
                    .foregroundStyle(AppTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            buttonRow
        }
        .taskColumn()
        .padding(.vertical, scale.space(AppTheme.Spacing.md))
        .background(AppTheme.Fill.subtle)
    }

    private var buttonRow: some View {
        HStack(spacing: scale.space(10)) {
            Text(note ?? "")
                .font(scale.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(note ?? "")
                .frame(maxWidth: .infinity, alignment: .leading)
            // The note gives way first: a button title is never cut.
            buttons.fixedSize()
        }
    }

    private var note: String? {
        if let note = footer.note { return note }
        return phase == .progress && footer.secondary.isEmpty ? "Finishes by itself." : nil
    }

    @ViewBuilder
    private var buttons: some View {
        ForEach(Array(footer.secondary.enumerated()), id: \.offset) { _, action in
            SecondaryActionButton(
                title: action.title, systemImage: action.symbol,
                role: action.isDestructive ? .destructive : .neutral, isEnabled: action.isEnabled, action: action.run
            )
        }
        switch phase {
        case .review:
            SecondaryActionButton(title: "Cancel", action: onLeave)
            if let primary = footer.primary {
                PrimaryActionButton(
                    title: primary.title, systemImage: primary.symbol ?? "arrow.right", style: .compact,
                    tint: primary.isDestructive ? .review : .accent, isEnabled: primary.isEnabled, action: primary.run
                )
            }
        case .progress:
            EmptyView()
        case .result:
            SecondaryActionButton(title: "Done", role: .accent, action: onLeave)
        }
    }
}
