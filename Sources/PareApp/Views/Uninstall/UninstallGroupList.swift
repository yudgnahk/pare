import PareCore
import SwiftUI

/// What the user can do in the grouped Review of one app.
struct UninstallGroupActions {
    let isOpen: (UninstallGroup) -> Bool
    let onToggleOpen: (UninstallGroup) -> Void
    let onTickGroup: (UninstallGroup, Bool) -> Void
    let onTickPath: (AppLeftover, Bool) -> Void
    /// How many paths of a group that is ticked path by path are drawn.
    let pathLimit: (UninstallGroup) -> Int
    let onShowMore: (UninstallGroup) -> Void
}

/// An app's files by what happens to them: to the Trash, the user's choice, stays.
struct UninstallGroupList: View {
    let item: AppUninstallItem
    let isEditable: Bool
    let actions: UninstallGroupActions

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        let groups = UninstallGroups.groups(for: item)
        VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
            if let copy = item.otherCopyPath {
                Label("Another copy is at \(copy). Only this copy moves; its data stays.", systemImage: "exclamationmark.triangle.fill")
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(UninstallGroupSection.allCases, id: \.self) { section in
                let listed = groups.filter { $0.kind.section == section }
                if !listed.isEmpty {
                    header(section)
                    ForEach(listed) { group in
                        UninstallGroupRow(item: item, group: group, isEditable: isEditable, actions: actions)
                    }
                }
            }
            if item.leftovers?.isEmpty == true, item.bundleState != .gone {
                Text("Nothing else was found.")
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
        .padding(.leading, scale.space(26))
    }

    private func header(_ section: UninstallGroupSection) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.sm)) {
            Text(UninstallGroupText.title(of: section))
                .font(scale.eyebrow)
                .foregroundStyle(AppTheme.textSecondary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: AppTheme.Spacing.sm)
            if let fact = UninstallGroupText.fact(of: section, item: item) {
                Text(fact)
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
        .padding(.top, scale.space(AppTheme.Spacing.xs))
    }
}

/// Words of the grouped Review; pure.
enum UninstallGroupText {
    static func title(of section: UninstallGroupSection) -> String {
        switch section {
        case .trash: return "GOES TO THE TRASH"
        case .yourChoice: return "YOUR CHOICE"
        case .stays: return "STAYS ON THIS MAC"
        }
    }

    static func fact(of section: UninstallGroupSection, item: AppUninstallItem) -> String? {
        switch section {
        case .trash: return item.canProceed ? ScanReportPresenter.formatExactBytes(item.totalBytes) : nil
        case .yourChoice: return "Starts unticked"
        case .stays: return nil
        }
    }

    static func count(_ count: Int) -> String { count == 1 ? "1 item" : "\(count) items" }

    static func ticked(_ ticked: Int, of total: Int) -> String { "\(ticked) of \(total) ticked" }

    /// The ticked part of a group that is ticked path by path; one size when that is none or all of it.
    static func size(ticked: Int64, of total: Int64) -> String {
        let whole = ScanReportPresenter.formatExactBytes(total)
        return ticked > 0 && ticked < total ? "\(ScanReportPresenter.formatExactBytes(ticked)) of \(whole)" : whole
    }

    /// The reason too: a tick read alone must say why the path is a question.
    static func spokenPath(_ leftover: AppLeftover) -> String {
        [leftover.category.rawValue, leftover.path, leftover.note].compactMap { $0 }.joined(separator: ", ")
    }

    static func spokenTick(_ tick: UninstallGroupTick) -> String {
        switch tick {
        case .on: return "ticked"
        case .off: return "not ticked"
        case .mixed: return "some ticked"
        }
    }
}

/// One group: its tick, count, size and warnings; opened, a line per path.
struct UninstallGroupRow: View {
    let item: AppUninstallItem
    let group: UninstallGroup
    let isEditable: Bool
    let actions: UninstallGroupActions

    @Environment(\.pareDisplayScale) private var scale

    private var tickedMembers: [AppLeftover] { group.members.filter(item.isTicked) }

    private var isOpen: Bool { !group.members.isEmpty && actions.isOpen(group) }

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(6)) {
            // Large text: the size and "Show paths" move under the title instead of squeezing it.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.sm)) {
                    mark
                    labels
                    Spacer(minLength: AppTheme.Spacing.sm)
                    facts
                }
                HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.sm)) {
                    mark
                    VStack(alignment: .leading, spacing: 2) {
                        labels
                        HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.sm)) { facts }
                    }
                    Spacer(minLength: 0)
                }
            }
            if isOpen {
                paths
                    .padding(.leading, scale.space(26))
            }
        }
    }

    @ViewBuilder
    private var paths: some View {
        if group.kind.needsPathTicks {
            let shown = UninstallPathLists.shown(group.members, limit: actions.pathLimit(group), isTicked: item.isTicked)
            let left = group.members.count - shown.count
            ForEach(shown) { pathLine($0) }
            if left > 0 {
                Button("Show \(min(left, UninstallPathLists.step)) more") { actions.onShowMore(group) }
                    .buttonStyle(.plain)
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.accentText)
                    .accessibilityLabel("Show more paths of \(group.kind.title)")
            }
        } else {
            ForEach(group.members) { pathLine($0) }
        }
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 2) {
            titleLine
            // A warning or hold reason is read without opening the paths.
            ForEach(group.notes, id: \.self) { note in
                Text(note)
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var facts: some View {
        if group.sizeBytes > 0 {
            Text(sizeText)
                .font(scale.rowMeta)
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
                .fixedSize()
        }
        if !group.members.isEmpty { pathsButton }
    }

    private var sizeText: String {
        guard group.kind.needsPathTicks else { return ScanReportPresenter.formatExactBytes(group.sizeBytes) }
        return UninstallGroupText.size(ticked: tickedMembers.reduce(0) { $0 + $1.sizeBytes }, of: group.sizeBytes)
    }

    private var countText: String {
        guard group.kind.needsPathTicks else { return UninstallGroupText.count(group.members.count) }
        return UninstallGroupText.ticked(tickedMembers.count, of: group.members.count)
    }

    private var titleLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: scale.space(6)) {
            Text(group.kind.title)
                .font(scale.caption)
                .foregroundStyle(AppTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if !group.members.isEmpty {
                Text(countText)
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder
    private var mark: some View {
        if group.kind.needsPathTicks {
            // The ticks are on the paths; the space keeps the titles in one line.
            Color.clear.frame(width: scale.scaled(16), height: 1)
        } else if let tick = group.tick {
            GroupCheckbox(tick: tick) { actions.onTickGroup(group, $0) }
                // The bundle always moves; only leftovers are a choice.
                .disabled(!isEditable || !group.kind.isTickable)
                .accessibilityLabel(group.kind.title)
                .accessibilityValue(UninstallGroupText.spokenTick(tick))
        } else {
            Image(systemName: "minus")
                .font(scale.font(11, weight: .semibold))
                .foregroundStyle(AppTheme.textTertiary)
                .frame(width: scale.scaled(16))
                .accessibilityHidden(true)
        }
    }

    private var pathsButton: some View {
        UninstallPathsButton(
            isOpen: isOpen, subject: group.kind.title, isChoice: group.kind.needsPathTicks && isEditable
        ) { actions.onToggleOpen(group) }
    }

    private func pathLine(_ leftover: AppLeftover) -> some View {
        HStack(spacing: scale.space(AppTheme.Spacing.sm)) {
            if group.kind.isTickable {
                Toggle("", isOn: Binding(get: { item.isTicked(leftover) }, set: { actions.onTickPath(leftover, $0) }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .disabled(!isEditable)
                    .accessibilityLabel(UninstallGroupText.spokenPath(leftover))
            }
            UninstallPathLine(
                title: leftover.category.rawValue, path: leftover.path,
                note: leftover.note, sizeBytes: leftover.sizeBytes, showsFinder: leftover.isReportOnly,
                wrapsPath: group.kind.needsPathTicks
            )
        }
    }
}

/// A checkbox that can read "some": a click on it ticks every member.
private struct GroupCheckbox: View {
    let tick: UninstallGroupTick
    let onSet: (Bool) -> Void

    var body: some View {
        // Two sources that differ draw the mixed state; only the first one reports the click.
        let sources = [
            Binding(get: { tick != .off }, set: { onSet($0) }),
            Binding(get: { tick == .on }, set: { _ in }),
        ]
        Toggle(sources: sources, isOn: \.self) { EmptyView() }
            .toggleStyle(.checkbox)
            .labelsHidden()
    }
}
