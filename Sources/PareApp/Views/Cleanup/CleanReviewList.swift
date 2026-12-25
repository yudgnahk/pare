import SwiftUI

/// The Review of a clean: its notes, what a refresh left out, then one closed card per category, biggest first.
struct CleanReviewList: View {
    let review: CleanReview
    var startsOpen = false
    var startsWithReasonsOpen = false

    var body: some View {
        CleanNoteList(notes: CleanTaskText.reviewNotes(review))
        CleanReasonList(lines: CleanTaskText.leftOutLines(review), startsOpen: startsWithReasonsOpen)
        // The tray's findings are the user's own picks: open, each with its path.
        let isTray = review.owner == .diskReview
        ForEach(review.groups) {
            CleanReviewGroupCard(group: $0, owner: review.owner, startsOpen: startsOpen != isTray)
        }
    }
}

/// One category: icon, title, its warning and its total; opened, its rows in steps and the line that folds the small ones.
struct CleanReviewGroupCard: View {
    let group: CleanReview.Group
    var owner = CleanOwner.selected
    var startsOpen = false

    @Environment(\.pareDisplayScale) private var scale
    @State private var isToggled = false
    @State private var isFoldOpen = false
    @State private var shownRows = CleanTaskText.rowStep
    @State private var shownFolded = CleanTaskText.rowStep

    private var isOpen: Bool { isToggled != startsOpen }

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
            Button { isToggled.toggle() } label: { header }
                .buttonStyle(.plain)
                .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            if isOpen { rows }
        }
        .padding(scale.space(AppTheme.Spacing.cardCompact))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.cardFill, in: RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous)
                .strokeBorder(AppTheme.Hairline.standard, lineWidth: 1)
        )
    }

    private var header: some View {
        HStack(spacing: scale.space(AppTheme.Spacing.sm)) {
            CleanDisclosureMark(isOpen: isOpen)
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(CleanTaskText.cardTitle(group, of: owner))
                    .font(scale.rowTitle)
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                // Seen without opening the card: it is why the category is Review.
                if let warning = CleanTaskText.groupWarning(group) {
                    Text(warning)
                        .font(scale.rowMeta)
                        .foregroundStyle(AppTheme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: AppTheme.Spacing.sm)
            Text(CleanTaskText.size(group.totals.whole))
                .font(scale.font(14, weight: .bold, design: .rounded))
                .foregroundStyle(AppTheme.warmText)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var icon: some View {
        if let category = group.category {
            CleanSectionView.groupIcon(category, scale: scale).accessibilityHidden(true)
        } else {
            Image(systemName: CleanTaskText.otherItemsSymbol)
                .font(scale.font(14, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: 22)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var rows: some View {
        VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
            stepped(group.rows, shown: $shownRows)
            if let fold = CleanTaskText.foldTitle(group) {
                Button { isFoldOpen.toggle() } label: { foldLine(fold) }
                    .buttonStyle(.plain)
                    .accessibilityValue(isFoldOpen ? "Expanded" : "Collapsed")
                if isFoldOpen { stepped(group.folded, shown: $shownFolded) }
            }
        }
        .padding(.leading, scale.space(24))
    }

    /// Never all at once: a category can hold thousands of rows.
    @ViewBuilder
    private func stepped(_ rows: [CleanReview.Row], shown: Binding<Int>) -> some View {
        ForEach(rows.prefix(shown.wrappedValue)) { CleanReviewRowView(row: $0, showsPath: owner == .diskReview) }
        if rows.count > shown.wrappedValue {
            Button(CleanTaskText.showMore(left: rows.count - shown.wrappedValue)) {
                shown.wrappedValue += CleanTaskText.rowStep
            }
            .buttonStyle(.plain)
            .font(scale.rowMeta)
            .foregroundStyle(AppTheme.accentText)
        }
    }

    private func foldLine(_ title: String) -> some View {
        HStack(spacing: scale.space(AppTheme.Spacing.sm)) {
            CleanDisclosureMark(isOpen: isFoldOpen)
            Text(title)
                .font(scale.rowMeta)
                .foregroundStyle(AppTheme.textSecondary)
            Spacer(minLength: AppTheme.Spacing.sm)
            Text(CleanTaskText.size(group.foldedPart))
                .font(scale.rowMeta)
                .foregroundStyle(AppTheme.textSecondary)
        }
        .contentShape(Rectangle())
    }
}

/// One folder of the clean: where it goes, its name, why the list held it back, its size; the path is the tooltip.
struct CleanReviewRowView: View, Equatable {
    let row: CleanReview.Row
    /// The tray's rows say where they are: the path is what the user picked.
    var showsPath = false

    @Environment(\.pareDisplayScale) private var scale

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.row == rhs.row && lhs.showsPath == rhs.showsPath }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.sm)) {
            Image(systemName: row.totals.icon)
                .font(scale.font(11, weight: .semibold))
                .foregroundStyle(row.totals.permanent.isEmpty ? AppTheme.textTertiary : AppTheme.warning)
                .frame(width: scale.scaled(16))
                .help(CleanTaskText.routeHelp(row))
                .accessibilityLabel(CleanTaskText.routeHelp(row))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.title)
                        .font(scale.font(13, weight: .medium))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if row.isReview { reviewTag }
                }
                if showsPath {
                    Text(row.folderPath)
                        .font(scale.rowMeta)
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if let note = CleanTaskText.rowNote(row) { noteLine(note) }
            }
            Spacer(minLength: AppTheme.Spacing.sm)
            Text(CleanTaskText.size(row.totals.whole))
                .font(scale.font(12, weight: .semibold, design: .rounded))
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(1)
        }
        .help(row.folderPath)
    }

    private var reviewTag: some View {
        Text(CleanTaskText.reviewTag)
            .font(scale.badge)
            .foregroundStyle(AppTheme.warning)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(AppTheme.warning.opacity(0.16), in: Capsule())
            .fixedSize()
    }

    /// A hold reason wraps; it is never cut.
    @ViewBuilder
    private func noteLine(_ note: String) -> some View {
        let isOnlyCopy = row.onlyCopyCount > 0
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if isOnlyCopy { Image(systemName: CleanTaskText.onlyCopySymbol).accessibilityHidden(true) }
            Text(note).fixedSize(horizontal: false, vertical: true)
        }
        .font(scale.rowMeta)
        .foregroundStyle(isOnlyCopy ? AppTheme.review : AppTheme.warning)
    }
}
