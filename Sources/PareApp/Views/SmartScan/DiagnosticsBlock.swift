import SwiftUI
import PareCore

/// "Needs your attention" under the hero: at most four short rows, each with one button that opens, reveals or copies.
struct DiagnosticsBlock: View {
    let content: AttentionContent
    let onAction: (DiagnosticAction) -> Void
    /// Opens the detail screen.
    let onShowAll: () -> Void

    @Environment(\.pareDisplayScale) private var scale
    @StateObject private var copyFeedback = AttentionCopyFeedback()
    @State private var width: CGFloat = 0

    var body: some View {
        if !content.digest.isEmpty {
            VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
                header
                AttentionRowList(
                    rows: content.digest.rows, content: content, isNarrow: isNarrow,
                    copyFeedback: copyFeedback, onAction: onAction, onShowDetail: onShowAll
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .readingAttentionWidth { width = $0 }
            .padding(.horizontal, scale.space(AppTheme.Spacing.xs))
        }
    }

    /// Unmeasured counts as wide, so the first frame is the common layout.
    private var isNarrow: Bool { width > 0 && width < scale.space(AttentionMetrics.narrowWidth) }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Needs your attention")
                .font(scale.font(11, weight: .semibold))
                .foregroundStyle(AppTheme.textTertiary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: scale.space(AppTheme.Spacing.sm))
            if let count = content.digest.showAllCount {
                Button(action: onShowAll) {
                    HStack(spacing: scale.space(2)) {
                        Text("Show all \(count)")
                        Image(systemName: "chevron.right").font(scale.font(9, weight: .semibold))
                    }
                    .font(scale.font(11, weight: .semibold))
                    .foregroundStyle(AppTheme.accentText)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel(content.showAllLabel ?? "")
            }
        }
    }
}

#if DEBUG
struct DiagnosticsBlock_Previews: PreviewProvider {
    static var previews: some View {
        DiagnosticsBlock(content: SnapshotFixtures.attention(SnapshotFixtures.attentionFindings), onAction: { _ in }, onShowAll: {})
            .padding(24)
            .frame(width: 760)
            .background(AppTheme.base)
    }
}
#endif
