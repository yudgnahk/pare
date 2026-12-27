import SwiftUI

/// macOS's own processes in one quiet line under the rows; the whole line shows or hides them.
struct ProcessMacOSLineView: View {
    let line: ProcessMacOSLine
    /// The keyboard is on it.
    let isFocused: Bool
    let action: () -> Void

    @Environment(\.pareDisplayScale) private var scale
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.4)
            Button(action: action) {
                HStack(spacing: AppTheme.Spacing.md) {
                    texts
                    Text(line.actionTitle)
                        .foregroundStyle(AppTheme.accentText)
                        .fixedSize()
                }
                .font(scale.caption)
                .monospacedDigit()
                .padding(.vertical, AppTheme.Spacing.xs)
                .frame(minHeight: scale.space(32))
                .hoverableRow(isHovered: $isHovered, verticalPadding: 0, restFill: isFocused ? AppTheme.Fill.subtle : .clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .overlay { if isFocused { ProcessFocusRing() } }
            .padding(.vertical, AppTheme.Spacing.xs)
            .help(ProcessMacOSLine.help)
            .accessibilityLabel("macOS processes")
            .accessibilityValue(line.accessibilityValue)
            .accessibilityHint(line.isShown ? "Hides them." : "Shows them.")
        }
    }

    /// Nothing is cut: without room beside each other the busy process gets a line of its own.
    private var texts: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AppTheme.Spacing.md) {
                summary.fixedSize()
                busy.fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                summary
                busy
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summary: some View {
        Text(line.summary).foregroundStyle(AppTheme.textSecondary)
    }

    @ViewBuilder
    private var busy: some View {
        if let text = line.busyText {
            Text(text).fontWeight(.semibold).foregroundStyle(AppTheme.textPrimary)
        }
    }
}
