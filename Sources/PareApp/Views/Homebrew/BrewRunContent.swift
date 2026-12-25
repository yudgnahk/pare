import SwiftUI

/// Progress and Result of a Homebrew batch: the facts the header has no room for, one row per target, the log.
struct BrewRunContent: View {
    let lines: [String]
    let lineColor: Color
    let items: [TaskItem]
    let log: [String]
    @Binding var isLogOpen: Bool

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(lines, id: \.self) { line in
                    Text(line)
                        .font(scale.font(12, weight: .semibold))
                        .foregroundStyle(lineColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        TaskItemList(items: items)
        BrewLogDisclosure(lines: log, isOpen: $isLogOpen)
    }
}

/// `Show log`: what brew printed, one click away.
struct BrewLogDisclosure: View {
    let lines: [String]
    @Binding var isOpen: Bool

    @Environment(\.pareDisplayScale) private var scale

    private static let height: CGFloat = 220

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
            HStack(spacing: scale.space(AppTheme.Spacing.sm)) {
                Button { isOpen.toggle() } label: {
                    Label(isOpen ? "Hide log" : "Show log", systemImage: isOpen ? "chevron.down" : "chevron.right")
                        .font(scale.caption)
                        .foregroundStyle(AppTheme.accentText)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Text(lines.count == 1 ? "1 line" : "\(lines.count) lines")
                    .font(scale.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            if isOpen {
                BrewLogView(lines: lines)
                    .frame(height: scale.space(Self.height))
                    .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous))
            }
        }
    }
}
