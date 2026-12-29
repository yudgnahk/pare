import SwiftUI

/// The rows the user finishes: why Pare leaves each one, and one button that only opens the store or the app.
struct UpdateHandoffList: View {
    let title: String
    let rows: [UpdateHandoffText.Row]
    let onOpen: (String) -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        if !rows.isEmpty {
            Text(title)
                .font(scale.font(13, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary)
                .padding(.top, scale.space(AppTheme.Spacing.sm))
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: scale.space(AppTheme.Spacing.sm)) {
                ForEach(rows) { UpdateHandoffRow(row: $0, onOpen: onOpen) }
            }
        }
    }
}

/// One app: its versions, the reason, what its button did. The new version is not a size, so it is not apricot.
private struct UpdateHandoffRow: View {
    let row: UpdateHandoffText.Row
    let onOpen: (String) -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        HStack(alignment: .top, spacing: scale.space(10)) {
            BrewCaskIcon(path: row.appPath, size: 24)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: scale.space(10)) {
                    Text(row.name)
                        .font(scale.rowTitle)
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    versions
                }
                if !row.reason.isEmpty { line(row.reason, color: AppTheme.textSecondary) }
                if let said = row.said { line(said, color: AppTheme.textPrimary) }
            }
            Spacer(minLength: AppTheme.Spacing.sm)
            trailing
        }
        .padding(.horizontal, scale.space(AppTheme.Spacing.md))
        .padding(.vertical, scale.space(AppTheme.Spacing.sm))
        .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous))
    }

    /// Reasons wrap; they are never cut.
    private func line(_ text: String, color: Color) -> some View {
        Text(text)
            .font(scale.rowMeta)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var trailing: some View {
        if row.isUpdated {
            Label(UpdateHandoffText.updated, systemImage: UpdateHandoffText.updatedSymbol)
                .font(scale.font(12, weight: .semibold))
                .foregroundStyle(AppTheme.success)
        } else if let button = row.button {
            SecondaryActionButton(title: button) { onOpen(row.id) }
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
