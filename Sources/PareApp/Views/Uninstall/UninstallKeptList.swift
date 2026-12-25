import PareCore
import SwiftUI

/// What stayed after an uninstall, grouped like the Review; every path keeps its reason and Show in Finder.
struct UninstallKeptList: View {
    let groups: [UninstallKeptGroup]
    /// Category name by path, for the lines of an opened group.
    let categories: [String: String]
    let isOpen: (UninstallKeptGroup) -> Bool
    let onToggleOpen: (UninstallKeptGroup) -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
            Text("KEPT")
                .font(scale.eyebrow)
                .foregroundStyle(AppTheme.textSecondary)
                .accessibilityAddTraits(.isHeader)
            ForEach(groups) { group in
                if let only = group.kept.first, group.kept.count == 1 {
                    UninstallPathLine(title: group.title, path: only.path, note: note(only.reason, in: group), showsFinder: true)
                } else {
                    row(group)
                }
            }
        }
        .padding(.leading, scale.space(26))
    }

    @ViewBuilder
    private func row(_ group: UninstallKeptGroup) -> some View {
        let open = isOpen(group)
        HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.sm)) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: scale.space(6)) {
                    Text(group.title)
                        .font(scale.rowMeta)
                        .foregroundStyle(AppTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(UninstallGroupText.count(group.kept.count))
                        .font(scale.rowMeta)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                ForEach(group.reasons.filter { $0 != group.title }, id: \.self) { reason in
                    Text(reason)
                        .font(scale.rowMeta)
                        .foregroundStyle(AppTheme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: AppTheme.Spacing.sm)
            UninstallPathsButton(isOpen: open, subject: group.title) { onToggleOpen(group) }
        }
        if open {
            ForEach(group.kept, id: \.path) { skip in
                // One shared reason is on the group row already.
                UninstallPathLine(
                    title: categories[skip.path] ?? "Kept", path: skip.path,
                    note: group.reasons.count > 1 ? skip.reason : nil, showsFinder: true
                )
            }
            .padding(.leading, scale.space(26))
        }
    }
}

extension UninstallKeptList {
    /// Nil when the group's name already is the reason.
    private func note(_ reason: String, in group: UninstallKeptGroup) -> String? {
        reason == group.title ? nil : reason
    }
}

/// "Show paths" and "Hide paths" of one group; "Choose…" when its paths are ticked one by one.
struct UninstallPathsButton: View {
    let isOpen: Bool
    let subject: String
    var isChoice = false
    let action: () -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        Button(action: action) {
            Label(isOpen ? "Hide paths" : (isChoice ? "Choose…" : "Show paths"), systemImage: isOpen ? "chevron.down" : "chevron.right")
                .labelStyle(.titleAndIcon)
                .font(scale.rowMeta)
                .foregroundStyle(AppTheme.accentText)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("\(isOpen ? "Hide" : (isChoice ? "Choose" : "Show")) paths of \(subject)")
    }
}
