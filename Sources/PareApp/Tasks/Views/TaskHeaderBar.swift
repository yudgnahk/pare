import SwiftUI

/// Fixed top bar of a task screen or sub-page: Back, title, one line of facts.
struct TaskHeaderBar: View {
    let header: TaskHeaderModel
    /// Nil hides Back and keeps its room, so the title stays put between phases.
    let onBack: (() -> Void)?
    let titleFocus: AccessibilityFocusState<Bool>.Binding

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(6)) {
            Button { onBack?() } label: {
                Label(header.backTitle, systemImage: "chevron.left")
                    .font(scale.caption)
                    .foregroundStyle(AppTheme.accentText)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(onBack == nil ? 0 : 1)
            .disabled(onBack == nil)
            .accessibilityHidden(onBack == nil)
            .accessibilityLabel("Back to \(header.backTitle)")

            Text(header.title)
                .font(scale.font(TaskScreenMetrics.titleSize, weight: .bold, design: .rounded))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused(titleFocus)

            if let facts = header.facts {
                Text(facts)
                    .font(scale.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(facts)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
        .padding(.top, AppTheme.Spacing.pageVertical)
        .padding(.bottom, AppTheme.Spacing.md)
    }
}
