import PareCore
import SwiftUI

/// One line per reason; clicking it shows the items that stayed.
struct SkipReasonList: View {
    let lines: [SkipReasonLine]

    @Environment(\.pareDisplayScale) private var scale
    @State private var expandedIDs: Set<String> = []

    init(lines: [SkipReasonLine], expanded: Set<String> = []) {
        self.lines = lines
        _expandedIDs = State(initialValue: expanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines) { line in
                let isExpanded = expandedIDs.contains(line.id)
                Button { toggle(line.id) } label: { header(line, isExpanded: isExpanded) }
                    .buttonStyle(.borderless)
                    .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                if isExpanded { items(of: line) }
            }
        }
    }

    private func toggle(_ id: String) {
        expandedIDs = expandedIDs.symmetricDifference([id])
    }

    private func header(_ line: SkipReasonLine, isExpanded: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(line.text)
                .font(scale.caption)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                .font(scale.font(9, weight: .semibold))
        }
        .foregroundStyle(AppTheme.textSecondary)
        .contentShape(Rectangle())
    }

    private func items(of line: SkipReasonLine) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(line.items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text((item.path as NSString).lastPathComponent)
                        .foregroundStyle(AppTheme.textPrimary)
                        .layoutPriority(1)
                    if let detail = item.detail {
                        Text("· \(detail)").foregroundStyle(AppTheme.textSecondary)
                    }
                }
                .lineLimit(1)
                .truncationMode(.middle)
                .help([item.path, item.detail].compactMap { $0 }.joined(separator: "\n"))
            }
            if line.hiddenCount > 0 {
                Text("and \(line.hiddenCount) more").foregroundStyle(AppTheme.textSecondary)
            }
        }
        .font(scale.font(11, weight: .medium))
        .padding(.leading, 12)
        .padding(.bottom, 4)
    }
}
