import SwiftUI
import PareCore

/// Above the table: search, how many processes, Many copies, and what another page asked to show.
struct ProcessListToolbar: View {
    static let copiesHelp = "The same program running several times, wherever each copy sits in the tree."

    /// Not observed here: the page passes `screen` once per change.
    let viewModel: ProcessMonitorViewModel
    let screen: ProcessScreenModel
    let density: ProcessColumns.Density

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
            // By density, not by fit: a layout that changed while typing would drop the keyboard focus.
            if density == .tight {
                search
                HStack(spacing: AppTheme.Spacing.md) { countAndCopies }
            } else {
                HStack(spacing: AppTheme.Spacing.md) {
                    search
                    countAndCopies
                }
            }
            if screen.showsCopies, !screen.kinds.isEmpty {
                ProcessKindStrip(kinds: screen.kinds) { viewModel.query = $0 }
            }
            if let text = screen.focusText {
                ProcessFocusLine(text: text) { viewModel.showAll() }
            }
        }
        .padding(.horizontal, AppTheme.Spacing.lg)
        .padding(.vertical, AppTheme.Spacing.md)
    }

    private var search: some View {
        SearchField(
            placeholder: "Search processes",
            text: Binding(get: { viewModel.query }, set: { viewModel.query = $0 }),
            maxWidth: density == .tight ? .infinity : SearchField.defaultMaxWidth,
            onEscape: viewModel.isAsking || screen.search != nil || !viewModel.query.isEmpty ? { viewModel.escape() } : nil
        )
    }

    @ViewBuilder
    private var countAndCopies: some View {
        Text(screen.countText)
            .font(scale.caption)
            .monospacedDigit()
            .foregroundStyle(AppTheme.textSecondary)
            .lineLimit(1)
            .fixedSize()
        Spacer(minLength: 0)
        if !screen.kinds.isEmpty { copiesButton }
    }

    private var copiesButton: some View {
        Button { viewModel.toggleCopies() } label: {
            HStack(spacing: AppTheme.Spacing.xs) {
                Text("Many copies \(screen.kinds.count)")
                    .monospacedDigit()
                Image(systemName: screen.showsCopies ? "chevron.down" : "chevron.right")
                    .font(scale.font(10, weight: .bold))
                    .frame(width: scale.space(12))
            }
            .font(scale.caption)
            .foregroundStyle(AppTheme.textSecondary)
            .lineLimit(1)
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Self.copiesHelp)
        .accessibilityLabel("Many copies, \(screen.kinds.count == 1 ? "1 program" : "\(screen.kinds.count) programs")")
        .accessibilityValue(screen.showsCopies ? "Open" : "Closed")
    }
}

/// Says that another page chose the rows, with the way back to all of them.
private struct ProcessFocusLine: View {
    let text: String
    let onShowAll: () -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        HStack(spacing: AppTheme.Spacing.sm) {
            Image(systemName: "line.3.horizontal.decrease.circle.fill")
                .foregroundStyle(AppTheme.accent)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(AppTheme.textPrimary)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Show All", action: onShowAll)
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.accentText)
                .fixedSize()
        }
        .font(scale.caption)
        .padding(.horizontal, AppTheme.Spacing.md)
        .padding(.vertical, AppTheme.Spacing.sm)
        .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.row, style: .continuous))
    }
}

/// A filter that leaves no row, with the way back.
struct ProcessNoMatchView: View {
    let text: String
    let buttonTitle: String
    let onClear: () -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        VStack(spacing: AppTheme.Spacing.md) {
            Text(text)
                .font(scale.body)
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(3)
            SecondaryActionButton(title: buttonTitle, action: onClear)
        }
        .padding(AppTheme.Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
