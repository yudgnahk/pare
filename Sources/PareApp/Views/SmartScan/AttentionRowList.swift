import SwiftUI
import PareCore

enum AttentionMetrics {
    /// Under this content width the fact moves under the title.
    static let narrowWidth: CGFloat = 620
    static let glyphWidth: CGFloat = 16
}

/// Rows of "Needs your attention": glyph, title, fact, and buttons in one column.
struct AttentionRowList: View {
    let rows: [DiagnosticDigest.Row]
    let content: AttentionContent
    let isNarrow: Bool
    /// The detail screen: second line and the command to copy under the title.
    var showsDetail = false
    var showsGlyph = true
    @ObservedObject var copyFeedback: AttentionCopyFeedback
    let onAction: (DiagnosticAction) -> Void
    /// The folded row's `Show`.
    var onShowDetail: () -> Void = {}

    @Environment(\.pareDisplayScale) private var scale
    /// Width of the widest button, so facts line up in one column.
    @State private var buttonColumn: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: scale.space(2)) {
                    HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.md)) {
                        glyph(for: row)
                        AttentionTitleCell(
                            row: row, showsFact: isNarrow, showsDetail: showsDetail,
                            actionTitle: buttonTitle(for: row), onPress: { press(row) }
                        )
                        if !isNarrow, let fact = row.fact {
                            AttentionFactText(fact: fact).accessibilityHidden(true)
                        }
                        button(for: row).frame(minWidth: buttonColumn, alignment: .trailing)
                    }
                    if showsDetail, AttentionDetailLines.has(row) {
                        AttentionDetailLines(row: row)
                            .padding(.leading, scale.space(AttentionMetrics.glyphWidth) + scale.space(AppTheme.Spacing.md))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onPreferenceChange(AttentionButtonWidthKey.self) { buttonColumn = $0 }
    }

    @ViewBuilder
    private func glyph(for row: DiagnosticDigest.Row) -> some View {
        if showsGlyph {
            Image(systemName: row.tier == .fixNow ? "exclamationmark.triangle.fill" : "archivebox")
                .font(scale.font(11, weight: .semibold))
                // Not apricot: that colour is space Pare can reclaim.
                .foregroundStyle(row.tier == .fixNow ? AppTheme.warning : AppTheme.textTertiary)
                .frame(width: scale.space(AttentionMetrics.glyphWidth))
                .accessibilityHidden(true)
        } else {
            Color.clear
                .frame(width: scale.space(AttentionMetrics.glyphWidth), height: 1)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func button(for row: DiagnosticDigest.Row) -> some View {
        if let title = buttonTitle(for: row) {
            Button { press(row) } label: {
                // The wider title keeps its room, so "Copied" does not move the fact.
                ZStack {
                    Text(restingTitle(for: row) ?? title).hidden()
                    Text(title)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
            .background(GeometryReader { geo in
                Color.clear.preference(key: AttentionButtonWidthKey.self, value: geo.size.width)
            })
            .help(content.button(for: row).flatMap(DiagnosticActionPerformer.help(for:)) ?? "")
            // VoiceOver presses it as the row's action.
            .accessibilityHidden(true)
        } else {
            Color.clear.frame(width: 0, height: 1).accessibilityHidden(true)
        }
    }

    private func restingTitle(for row: DiagnosticDigest.Row) -> String? {
        if row.opensDetail { return "Show" }
        return content.button(for: row).map(DiagnosticActionPerformer.title(for:))
    }

    private func buttonTitle(for row: DiagnosticDigest.Row) -> String? {
        copyFeedback.copiedRowID == row.id ? "Copied" : restingTitle(for: row)
    }

    private func press(_ row: DiagnosticDigest.Row) {
        if row.opensDetail { return onShowDetail() }
        guard let action = content.button(for: row) else { return }
        onAction(action)
        if case .copyCommand = action { copyFeedback.show(rowID: row.id) }
    }
}

/// A size, count or age; never cut.
struct AttentionFactText: View {
    let fact: String
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        Text(fact)
            .font(scale.font(12, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(AppTheme.textSecondary)
            .lineLimit(1)
            .fixedSize()
    }
}

/// Title, tag and what sits under them; one VoiceOver element with the button as its action.
private struct AttentionTitleCell: View {
    let row: DiagnosticDigest.Row
    let showsFact: Bool
    let showsDetail: Bool
    let actionTitle: String?
    let onPress: () -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(2)) {
            HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.sm)) {
                Text(row.title)
                    .font(scale.font(12, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                if let tag = row.tag {
                    // Often a file name: it gives way before the title does.
                    Text(tag)
                        .font(scale.badge)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, scale.space(5))
                        .padding(.vertical, scale.space(1))
                        .background(AppTheme.Fill.control, in: RoundedRectangle(cornerRadius: AppTheme.Radius.badge))
                }
            }
            if showsFact, let fact = row.fact { AttentionFactText(fact: fact) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(AttentionContent.tooltip(for: row))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AttentionContent.spokenLabel(for: row))
        .accessibilityValue(showsDetail ? AttentionDetailLines.spoken(row) : "")
        .accessibilityHint(showsDetail ? row.detail : AttentionContent.tooltip(for: row))
        .modifier(NamedAccessibilityAction(title: actionTitle, run: onPress))
    }
}

/// The detail screen's second line and the command a button copies, so it is read before it is pasted.
private struct AttentionDetailLines: View {
    let row: DiagnosticDigest.Row
    @Environment(\.pareDisplayScale) private var scale

    static func has(_ row: DiagnosticDigest.Row) -> Bool {
        row.secondLine != nil || AttentionContent.commandLine(of: row) != nil
    }

    static func spoken(_ row: DiagnosticDigest.Row) -> String {
        [row.secondLine, AttentionContent.commandLine(of: row)].compactMap { $0 }.joined(separator: " ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(2)) {
            if let second = row.secondLine {
                Text(second)
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.textSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let command = AttentionContent.commandLine(of: row) {
                Text(command)
                    .font(scale.logMono)
                    .foregroundStyle(AppTheme.textSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(AttentionContent.tooltip(for: row))
        // The title cell reads these lines as its value.
        .accessibilityHidden(true)
    }
}

private struct NamedAccessibilityAction: ViewModifier {
    let title: String?
    let run: () -> Void

    func body(content: Content) -> some View {
        if let title {
            content.accessibilityAction(named: Text(title), run)
        } else {
            content
        }
    }
}

/// The widest button of a list.
private struct AttentionButtonWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Reports the width its view was given.
struct AttentionWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

extension View {
    /// Calls `onChange` with this view's width, for the narrow layout.
    func readingAttentionWidth(_ onChange: @escaping (CGFloat) -> Void) -> some View {
        background(GeometryReader { geo in Color.clear.preference(key: AttentionWidthKey.self, value: geo.size.width) })
            .onPreferenceChange(AttentionWidthKey.self, perform: onChange)
    }
}
