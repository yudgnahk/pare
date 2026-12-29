import AppKit
import SwiftUI

/// What Homebrew removes for good and what stays, per cask or as a list of formulae, then the exact commands.
struct BrewUninstallReview: View {
    let text: BrewUninstallReviewText
    let commands: [[String]]

    @Environment(\.pareDisplayScale) private var scale
    @State private var openRows: Set<String>

    init(text: BrewUninstallReviewText, commands: [[String]], openRows: Set<String> = []) {
        (self.text, self.commands) = (text, commands)
        _openRows = State(initialValue: openRows)
    }

    var body: some View {
        if let cask = text.casks.first, text.casks.count == 1 {
            caskHeader(cask)
            BrewCaskGroups(row: cask)
        } else if !text.casks.isEmpty {
            ForEach(text.casks) { caskRow($0) }
        } else {
            formulae
        }
        BrewCommandBlock(commands: commands)
    }

    // MARK: - One cask

    private func caskHeader(_ row: BrewUninstallReviewText.CaskRow) -> some View {
        HStack(spacing: scale.space(AppTheme.Spacing.md)) {
            BrewCaskIcon(path: row.appPath, size: 56)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.sm)) {
                    Text(row.name)
                        .font(scale.rowTitle)
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(row.version)
                        .font(scale.rowMeta)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                Text("cask \(row.id)")
                    .font(scale.logMono)
                    .foregroundStyle(AppTheme.textSecondary)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
        }
    }

    // MARK: - Several casks

    private func caskRow(_ row: BrewUninstallReviewText.CaskRow) -> some View {
        let isOpen = openRows.contains(row.id)
        return VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
            HStack(spacing: scale.space(10)) {
                Button { toggle(row.id) } label: {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(scale.font(11, weight: .semibold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(isOpen ? "Hide" : "Show") what Homebrew removes of \(row.name)")
                BrewCaskIcon(path: row.appPath, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name)
                        .font(scale.rowTitle)
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    // What goes is never cut.
                    Text(row.summary)
                        .font(scale.rowMeta)
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Text(row.id)
                    .font(scale.logMono)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
            }
            if isOpen { BrewCaskGroups(row: row) }
        }
        .padding(scale.space(AppTheme.Spacing.md))
        .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous))
    }

    private func toggle(_ id: String) {
        openRows = openRows.symmetricDifference([id])
    }

    // MARK: - Formulae

    private var formulae: some View {
        TaskGroupCard(title: BrewUninstallReviewText.removedTitle, count: text.formulae.count) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(text.formulae, id: \.self) { name in
                    Text(name)
                        .font(scale.logMono)
                        .foregroundStyle(AppTheme.textPrimary)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

/// The two groups of one cask: what Homebrew deletes, and what it leaves as far as Pare can tell.
struct BrewCaskGroups: View {
    let row: BrewUninstallReviewText.CaskRow

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        TaskGroupCard(title: row.removedTitle, detail: row.removedDetail) { lines(row.removed) }
        if !row.stays.isEmpty {
            TaskGroupCard(title: BrewUninstallReviewText.staysTitle) { lines(row.stays) }
        }
    }

    private func lines(_ lines: [BrewUninstallReviewText.Line]) -> some View {
        ForEach(lines) { line in
            VStack(alignment: .leading, spacing: 2) {
                Text(line.title)
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.textPrimary)
                if let detail = line.detail {
                    Text(detail)
                        .font(scale.rowMeta)
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

/// The app's own icon when Homebrew named its path, else a box.
struct BrewCaskIcon: View {
    let path: String?
    let size: CGFloat

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        Group {
            if let path, FileManager.default.fileExists(atPath: path) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
            } else {
                Image(systemName: "shippingbox.fill")
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.18)
                    .foregroundStyle(AppTheme.textTertiary)
            }
        }
        .frame(width: scale.scaled(size), height: scale.scaled(size))
        .accessibilityHidden(true)
    }
}
