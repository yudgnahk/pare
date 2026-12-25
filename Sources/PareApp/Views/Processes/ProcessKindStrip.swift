import SwiftUI
import PareCore

/// Processes that run many copies (an MCP server under each agent), totalled by name across the tree.
struct ProcessKindStrip: View {
    let kinds: [ProcessKindTotal]
    var onSelect: (String) -> Void = { _ in }

    var body: some View {
        FlowLayout(spacing: 6, lineSpacing: 6, alignment: .leading) {
            ForEach(kinds) { kind in
                ProcessKindChip(kind: kind) { onSelect(kind.name) }
            }
        }
    }
}

private struct ProcessKindChip: View {
    let kind: ProcessKindTotal
    let action: () -> Void
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        Button(action: action) {
            Text("\(kind.name) ×\(kind.processCount) · \(ProcessFormat.memory(kind.footprintBytes))")
                .font(scale.font(12, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
                // A long name gives way, never the numbers after it.
                .truncationMode(.middle)
                .padding(.horizontal, AppTheme.Spacing.sm)
                .padding(.vertical, 4)
                .background(AppTheme.Fill.subtle, in: Capsule())
        }
        .buttonStyle(.plain)
        .help("\(ProcessFormat.memory(kind.residentBytes)) in RAM now. Click to show only these.")
        .accessibilityLabel("\(kind.name), \(kind.processCount) copies, \(ProcessFormat.memory(kind.footprintBytes))")
    }
}

#if DEBUG
struct ProcessKindStrip_Previews: PreviewProvider {
    static var previews: some View {
        ProcessKindStrip(kinds: [
            ProcessKindTotal(name: "code-review-graph serve", processCount: 20, footprintBytes: 1_600 << 20, residentBytes: 420 << 20),
            ProcessKindTotal(name: "gitnexus mcp", processCount: 20, footprintBytes: 860 << 20, residentBytes: 310 << 20),
            ProcessKindTotal(name: "Claude Code", processCount: 6, footprintBytes: 2_100 << 20, residentBytes: 980 << 20)
        ])
        .frame(width: 760)
        .padding(24)
        .background(AppTheme.base)
        .previewDisplayName("ProcessKindStrip")
    }
}
#endif
