import PareCore
import SwiftUI

/// Heavy apps that may be quit, on one line: as many as fit. A click ticks the row and never quits.
struct QuitSuggestionStrip: View {
    let suggestions: [QuitSuggestion]
    let isQuitting: Bool
    let onSelect: (ProcessID) -> Void

    /// Before scale.
    private static let minChipWidth: CGFloat = 200
    private static let maxChipWidth: CGFloat = 320

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        // The eyebrow stands beside the chips while two still fit, which leaves the list a row more.
        ViewThatFits(in: .horizontal) {
            beside(QuitSuggestions.limit)
            beside(QuitSuggestions.limit - 1)
            VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
                eyebrow
                chips(1)
            }
        }
    }

    private func beside(_ count: Int) -> some View {
        HStack(spacing: AppTheme.Spacing.md) {
            eyebrow
            line(count)
        }
    }

    private var eyebrow: some View {
        Text("HEAVY, CAN QUIT")
            .font(scale.eyebrow)
            .tracking(1.1)
            .foregroundStyle(AppTheme.textSecondary)
            .lineLimit(1)
            .fixedSize()
    }

    /// The ideal width is what `ViewThatFits` compares, so a long name or a new number never changes the count.
    private func line(_ count: Int) -> some View {
        let shown = CGFloat(min(count, suggestions.count))
        let width = shown * scale.scaled(Self.minChipWidth) + max(shown - 1, 0) * AppTheme.Spacing.md
        return chips(count).frame(minWidth: width, idealWidth: width, maxWidth: .infinity, alignment: .leading)
    }

    private func chips(_ count: Int) -> some View {
        HStack(spacing: AppTheme.Spacing.md) {
            ForEach(suggestions.prefix(count)) { suggestion in
                QuitSuggestionChip(suggestion: suggestion) { onSelect(suggestion.id) }
                    .frame(maxWidth: scale.scaled(Self.maxChipWidth))
            }
        }
        .disabled(isQuitting)
    }
}

private struct QuitSuggestionChip: View {
    let suggestion: QuitSuggestion
    let action: () -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        Button(action: action) {
            HStack(spacing: AppTheme.Spacing.sm) {
                ProcessIconView(source: suggestion.icon, size: scale.space(22))
                texts
            }
            .padding(.horizontal, AppTheme.Spacing.sm)
            .padding(.vertical, 6)
            .background(fill, in: RoundedRectangle(cornerRadius: AppTheme.Radius.row, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .help(suggestion.name)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(suggestion.isSelected ? .isSelected : [])
    }

    /// The facts get the chip's whole width: a size must never be cut.
    private var texts: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: AppTheme.Spacing.sm) {
                Text(suggestion.name)
                    .font(scale.font(13, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                state
            }
            Text([suggestion.evidence, suggestion.memoryText].compactMap { $0 }.joined(separator: " · "))
                .font(scale.rowMeta)
                .monospacedDigit()
                .foregroundStyle(AppTheme.textSecondary)
        }
        .lineLimit(1)
    }

    /// The longer word holds the width, so ticking moves nothing.
    private var state: some View {
        ZStack(alignment: .trailing) {
            Text("Selected").hidden()
            Text(suggestion.isSelected ? "Selected" : "Select")
        }
        .font(scale.micro)
        .foregroundStyle(suggestion.isSelected ? AppTheme.warmText : AppTheme.accentText)
        .fixedSize()
    }

    private var fill: Color {
        suggestion.isSelected ? ProcessRowStyle.tickedWash.color : AppTheme.Fill.control
    }

    private var spoken: String {
        let facts = [suggestion.name, suggestion.evidence, suggestion.memoryText].compactMap { $0 }.joined(separator: ", ")
        return facts + (suggestion.isSelected ? ". Selected." : ". Select.")
    }
}
