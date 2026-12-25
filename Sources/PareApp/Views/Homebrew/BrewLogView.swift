import SwiftUI

/// What brew printed, in terminal colours; follows the newest line.
struct BrewLogView: View {
    let lines: [String]

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        Text(line)
                            .font(scale.font(11, design: .monospaced))
                            .foregroundStyle(Self.color(of: line))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 1)
                            .id(index)
                    }
                }
                .padding(.vertical, 8)
            }
            .background(AppTheme.Fill.subtle)
            .onChange(of: lines.count) { _ in
                if let last = lines.indices.last {
                    withAnimation(.linear(duration: 0.1)) {
                        proxy.scrollTo(last, anchor: .bottom)
                    }
                }
            }
        }
    }

    /// A line brew or Pare marked as an error.
    static func isFailure(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("error") || lower.contains("fail")
    }

    private static func color(of line: String) -> Color {
        // Terminal-style output: system colors intentionally kept, not AppTheme tokens; they already adapt.
        if isFailure(line) { return .red.opacity(0.9) }
        let lower = line.lowercased()
        if lower.contains("warning") || lower.contains("warn") { return .yellow.opacity(0.9) }
        if lower.contains("==>") { return .cyan.opacity(0.9) }
        return AppTheme.textSecondary
    }
}
