import AppKit
import SwiftUI

/// What went wrong, and the commands that put it right.
struct TerminalCommandRow: View {
    let title: String
    let commands: [String]
    /// Zero inside a column that has its own margins.
    var horizontalPadding: CGFloat = 20
    /// Nil shows every line, for commands that must be read before they are run.
    var lineLimit: Int? = 4
    @Environment(\.pareDisplayScale) private var scale

    private var text: String { commands.joined(separator: "\n") }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(scale.font(12, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(text)
                    .font(scale.font(11, design: .monospaced))
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(lineLimit)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            SecondaryActionButton(title: "Copy Command", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 12)
    }
}
