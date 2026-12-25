import SwiftUI

/// A second question inside a task. The safe answer comes first; `TaskScreen` gives it Esc and Return.
struct InlineQuestionCard: View {
    let question: InlineQuestion

    @Environment(\.pareDisplayScale) private var scale
    @AccessibilityFocusState private var isFocused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous)
        VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.md)) {
            HStack(alignment: .top, spacing: scale.space(10)) {
                Image(systemName: "questionmark.circle.fill")
                    .foregroundStyle(AppTheme.warning)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(question.title)
                        .font(scale.rowTitle)
                        .foregroundStyle(AppTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(question.detail)
                        .font(scale.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityFocused($isFocused)
            }
            HStack(spacing: scale.space(AppTheme.Spacing.sm)) {
                Spacer(minLength: 0)
                SecondaryActionButton(
                    title: question.safe.title, systemImage: question.safe.symbol, role: .accent,
                    isEnabled: question.safe.isEnabled, action: once(question.safe)
                )
                if let risky = question.risky {
                    SecondaryActionButton(
                        title: risky.title, systemImage: risky.symbol,
                        role: risky.isDestructive ? .destructive : .neutral, isEnabled: risky.isEnabled, action: once(risky)
                    )
                }
            }
        }
        .padding(scale.space(AppTheme.Spacing.cardCompact))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.warning.opacity(0.08), in: shape)
        .overlay(shape.strokeBorder(AppTheme.warning.opacity(0.24), lineWidth: 1))
        .onAppear {
            isFocused = true
            TaskAnnouncer.post("\(question.title). \(question.detail) Return answers \(question.safe.title).")
        }
    }

    /// Another question can take this one's place under the pointer; a double click must not answer both.
    @MainActor
    private func once(_ answer: TaskAction) -> () -> Void {
        { RepeatedClick.ignoring(answer.run) }
    }
}
