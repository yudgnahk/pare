import PareCore
import SwiftUI

/// The exact commands Homebrew will run, selectable; the first five, then what the rest are.
struct BrewCommandBlock: View {
    let commands: [[String]]

    @Environment(\.pareDisplayScale) private var scale

    static let maxVisible = 5

    private var lines: [String] {
        BrewBulkPlanning.commandPreviewLines(commands: commands, maxVisible: Self.maxVisible)
    }

    /// Only when the lines don't show every command.
    private var patternSummary: String? {
        guard commands.count > Self.maxVisible else { return nil }
        return BrewBulkPlanning.commandPatternSummary(commands: commands)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(commands.count > 1 ? "Homebrew commands" : "Homebrew command")
                .font(scale.font(12, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(scale.font(12, design: .monospaced))
                        .foregroundStyle(AppTheme.textPrimary)
                        .textSelection(.enabled)
                }
            }
            if let patternSummary {
                Text(patternSummary)
                    .font(scale.font(12))
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
