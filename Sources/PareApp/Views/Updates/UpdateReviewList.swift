import SwiftUI

/// The rows of an update Review with their ticks, the casks that update themselves, the exact commands, then what needs a password.
struct UpdateReviewList: View {
    let text: UpdateReviewText
    @Binding var areCommandsOpen: Bool
    let onToggle: (String) -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        if text.isEmpty {
            Text(UpdateReviewText.nothingLeft)
                .font(scale.rowTitle)
                .foregroundStyle(AppTheme.textSecondary)
        }
        if let title = text.homebrewTitle {
            Text(title)
                .font(scale.font(13, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary)
                .accessibilityAddTraits(.isHeader)
        }
        if !text.rows.isEmpty { rows(text.rows) }
        if !text.selfUpdating.isEmpty {
            groupHeader(UpdateReviewText.selfUpdatingTitle, note: text.selfUpdatingNote)
            rows(text.selfUpdating)
        }
        ForEach(text.notes, id: \.self) { note in
            Text(note)
                .font(scale.rowMeta)
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if !text.commandLines.isEmpty { commands }
        if !text.passwordRows.isEmpty { passwordGroup }
    }

    /// Casks only Terminal can upgrade: their rows, then the one command, never cut.
    @ViewBuilder
    private var passwordGroup: some View {
        groupHeader(UpdateReviewText.passwordTitle, note: text.passwordNote)
            .help(UpdateReviewText.passwordHelp)
        rows(text.passwordRows)
        if !text.passwordCommandLines.isEmpty {
            TerminalCommandRow(
                title: UpdateReviewText.passwordCommandTitle, commands: text.passwordCommandLines, horizontalPadding: 0, lineLimit: nil
            )
        }
    }

    private func groupHeader(_ title: String, note: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(scale.font(13, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary)
            Spacer(minLength: AppTheme.Spacing.sm)
            if let note {
                Text(note)
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
        .padding(.top, scale.space(AppTheme.Spacing.sm))
        .accessibilityElement(children: .combine)
    }

    private func rows(_ rows: [UpdateReviewText.Row]) -> some View {
        VStack(spacing: scale.space(AppTheme.Spacing.sm)) {
            ForEach(rows) { UpdateReviewRow(row: $0, onToggle: onToggle) }
        }
    }

    /// Closed until asked for; what it shows is what runs.
    private var commands: some View {
        VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
            Button { areCommandsOpen.toggle() } label: {
                Label(text.commandsTitle, systemImage: areCommandsOpen ? "chevron.down" : "chevron.right")
                    .font(scale.caption)
                    .foregroundStyle(AppTheme.accentText)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(areCommandsOpen ? "Hide commands" : "Show \(text.commandLines.count) commands")
            if areCommandsOpen {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(text.commandLines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(scale.font(12, design: .monospaced))
                            .foregroundStyle(AppTheme.textPrimary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// One package: its tick, what it is, and the versions; the new one is not a size, so it is not apricot.
private struct UpdateReviewRow: View {
    let row: UpdateReviewText.Row
    let onToggle: (String) -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        HStack(spacing: scale.space(10)) {
            Toggle("", isOn: Binding(get: { row.isTicked }, set: { _ in onToggle(row.id) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .accessibilityLabel(row.needsPassword ? "Put \(row.name) in the command for Terminal" : "Upgrade \(row.name)")
            icon
            Text(row.name)
                .font(scale.rowTitle)
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
            if row.updatesItself { Badge(text: "auto", color: AppTheme.accent) }
            if row.isOpen {
                Text(UpdateReviewText.open)
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.warning)
                    .help(UpdateReviewText.openHelp)
            }
            Spacer(minLength: AppTheme.Spacing.sm)
            versions
            Text(row.kind)
                .font(scale.rowMeta)
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: scale.scaled(56), alignment: .trailing)
        }
        .padding(.horizontal, scale.space(AppTheme.Spacing.md))
        .padding(.vertical, scale.space(AppTheme.Spacing.sm))
        .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous))
    }

    @ViewBuilder
    private var icon: some View {
        if row.kind == "cask" {
            BrewCaskIcon(path: row.appPath, size: 24)
        } else {
            Image(systemName: "terminal")
                .font(scale.font(14, weight: .medium))
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: scale.scaled(24), height: scale.scaled(24))
                .accessibilityHidden(true)
        }
    }

    private var versions: some View {
        HStack(spacing: 6) {
            Text(row.installed)
                .font(scale.rowMono)
                .foregroundStyle(AppTheme.textSecondary)
            Image(systemName: "arrow.right")
                .font(scale.font(10))
                .foregroundStyle(AppTheme.textSecondary)
            Text(row.new)
                .font(scale.font(12, weight: .semibold, design: .monospaced))
                .foregroundStyle(AppTheme.textPrimary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.installed) to \(row.new)")
    }
}
