import SwiftUI
import PareCore

/// The sub-page behind `Show all`: every diagnostic of the shown scan. A newer scan rebuilds it.
struct AttentionDetailView: View {
    @ObservedObject var viewModel: ScanDashboardViewModel
    let onShowProcesses: ([Int32]) -> Void
    let onBack: () -> Void

    var body: some View {
        AttentionDetailScreen(content: viewModel.attention, onBack: onBack) { action in
            DiagnosticActionPerformer(reveal: { viewModel.revealInFinder(path: $0) }, showProcesses: onShowProcesses).perform(action)
        }
    }
}

struct AttentionDetailScreen: View {
    static let title = "Needs your attention"
    static let emptyText = "Nothing needs attention."

    let content: AttentionContent
    let onBack: () -> Void
    let onAction: (DiagnosticAction) -> Void

    @Environment(\.pareDisplayScale) private var scale
    @StateObject private var copyFeedback = AttentionCopyFeedback()
    /// Nil until the user opens or closes a group.
    @State private var chosenGroups: Set<String>?
    @State private var width: CGFloat = 0

    var body: some View {
        SubPageScreen(
            header: TaskHeaderModel(
                backTitle: "Smart Scan", title: Self.title, facts: content.facts, announcement: Self.title
            ),
            onBack: onBack
        ) {
            if content.digest.itemCount == 0 {
                Text(Self.emptyText)
                    .font(scale.body)
                    .foregroundStyle(AppTheme.textSecondary)
            } else {
                VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.lg)) {
                    fixNow
                    yoursToRemove
                }
                .readingAttentionWidth { width = $0 }
            }
        }
    }

    private var isNarrow: Bool { width > 0 && width < scale.space(AttentionMetrics.narrowWidth) }

    @ViewBuilder
    private var fixNow: some View {
        if !content.digest.fixNow.isEmpty {
            VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
                sectionTitle("Fix now", fact: nil)
                AttentionCard { grid(content.digest.fixNow, showsGlyph: true) }
            }
        }
    }

    @ViewBuilder
    private var yoursToRemove: some View {
        if !content.digest.groups.isEmpty {
            let open = content.openGroupIDs(chosen: chosenGroups)
            VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
                sectionTitle("Yours to remove", fact: content.digest.yoursToRemoveFact)
                ForEach(content.digest.groups) { group in
                    AttentionCard {
                        groupHeader(group, isOpen: open.contains(group.id)) { toggle(group.id, in: open) }
                        if open.contains(group.id) { grid(group.rows, showsGlyph: false) }
                    }
                }
            }
        }
    }

    private func grid(_ rows: [DiagnosticDigest.Row], showsGlyph: Bool) -> some View {
        AttentionRowList(
            rows: rows, content: content, isNarrow: isNarrow, showsDetail: true, showsGlyph: showsGlyph,
            copyFeedback: copyFeedback, onAction: onAction
        )
    }

    private func toggle(_ id: String, in open: Set<String>) {
        chosenGroups = open.contains(id) ? open.subtracting([id]) : open.union([id])
    }

    private func sectionTitle(_ title: String, fact: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(scale.font(11, weight: .semibold))
                .foregroundStyle(AppTheme.textTertiary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: scale.space(AppTheme.Spacing.sm))
            if let fact { AttentionFactText(fact: fact) }
        }
        .padding(.horizontal, scale.space(AppTheme.Spacing.xs))
        .accessibilityElement(children: .combine)
    }

    private func groupHeader(_ group: DiagnosticDigest.Group, isOpen: Bool, onToggle: @escaping () -> Void) -> some View {
        Button(action: onToggle) {
            HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.md)) {
                Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                    .font(scale.font(10, weight: .semibold))
                    .foregroundStyle(AppTheme.textTertiary)
                    .frame(width: scale.space(AttentionMetrics.glyphWidth))
                Text("\(group.title) · \(group.rows.count)")
                    .font(scale.font(13, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: scale.space(AppTheme.Spacing.sm))
                AttentionFactText(fact: group.fact)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(group.title), \(group.rows.count == 1 ? "1 item" : "\(group.rows.count) items"), \(group.fact)")
        .accessibilityValue(isOpen ? "Open" : "Closed")
    }
}

/// The card of one section or group.
private struct AttentionCard<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.md)) {
            content()
        }
        .padding(scale.space(AppTheme.Spacing.cardCompact))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.cardFill, in: RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous)
                .strokeBorder(AppTheme.Hairline.standard, lineWidth: 1)
        )
    }
}
