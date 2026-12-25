import SwiftUI

/// Fixed bottom bar: the note at the left, then extras, then Cancel and the primary, or Done.
struct TaskFooterBar: View {
    let phase: TaskPhase
    let footer: TaskFooterModel
    let onLeave: () -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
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
        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
        .padding(.vertical, scale.space(AppTheme.Spacing.md))
        .background(AppTheme.Fill.subtle)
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
