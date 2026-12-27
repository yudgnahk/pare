import SwiftUI
import PareCore

/// One clean category: header with a checkbox for all its rows and its total, its rows, then the fold row.
struct CleanSectionView: View {
    @ObservedObject var viewModel: ScanDashboardViewModel
    let section: CleanSection
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        let group = section.group
        let isExpanded = viewModel.isCleanExpanded(group)
        let tick = viewModel.sectionTick(section)
        let title = ScanDashboardViewModel.cleanTitle(group)
        VStack(alignment: .leading, spacing: 6) {
            DisclosureSelectRow(
                style: .category,
                title: title,
                subtitle: ScanDashboardViewModel.cleanVisibleSubtitle(group),
                help: ScanDashboardViewModel.cleanHeaderHelp(group),
                sizeText: viewModel.cleanSizeText(section),
                spokenSize: viewModel.cleanSpokenSize(section),
                isExpanded: isExpanded,
                selection: TriSelectionState(viewModel.cleanSelectionState(section)),
                isSelectable: tick.isOffered,
                selectHelp: tick.help,
                selectLabel: tick.label(title: title),
                onToggleSelect: { viewModel.toggleCleanSection(section) },
                onToggleExpand: { viewModel.toggleCleanExpanded(group) }
            ) {
                Self.groupIcon(group, scale: scale)
            }
            if isExpanded {
                rows
            }
        }
        .padding(8)
        .background(block(isExpanded: isExpanded))
    }

    /// An outline ties an open section's rows to its own header, not to the closed one above.
    private func block(isExpanded: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous)
        return shape
            .fill(AppTheme.Hairline.faint.opacity(isExpanded ? 1 : 0.5))
            .overlay(shape.strokeBorder(isExpanded ? AppTheme.Hairline.strong : .clear, lineWidth: 1))
    }

    private var rows: some View {
        VStack(spacing: 5) {
            if let picks = viewModel.reviewPicksBar(for: section) {
                ReviewPicksBar(viewModel: viewModel, content: picks)
            }
            ForEach(section.rows) { rowView($0) }
            if section.hiddenRowCount > 0 { moreButton(section.hiddenRowCount, isSmall: false) }
            if section.smallRowCount > 0 { smallRows }
        }
        .padding(.leading, 8)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var smallRows: some View {
        let group = section.group
        let isExpanded = viewModel.isSmallRowsExpanded(group)
        let tick = viewModel.smallRowsTick(section)
        let title = ScanDashboardViewModel.smallRowsTitle(section.smallRowCount)
        DisclosureSelectRow(
            style: .tool,
            title: title,
            sizeText: ScanReportPresenter.formatFindingSize(
                bytes: section.smallBytes, isComplete: !section.smallHasPartialSize
            ),
            isExpanded: isExpanded,
            selection: TriSelectionState(viewModel.smallRowsSelectionState(section)),
            isSelectable: tick.isOffered,
            selectHelp: tick.help,
            selectLabel: tick.label(title: "\(title) of \(ScanDashboardViewModel.cleanTitle(group))"),
            onToggleSelect: { viewModel.toggleSmallRows(section) },
            onToggleExpand: { viewModel.toggleSmallRowsExpanded(group) }
        ) {
            Image(systemName: "square.stack.3d.down.right")
                .font(scale.font(13, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: 20)
        }
        if isExpanded {
            VStack(spacing: 5) {
                ForEach(section.smallRows) { rowView($0) }
                if section.hiddenSmallRowCount > 0 { moreButton(section.hiddenSmallRowCount, isSmall: true) }
            }
            .padding(.leading, 12)
        }
    }

    private func rowView(_ row: CleanRow) -> some View {
        let folder = ScanDashboardViewModel.folderRow(row)
        return CleanRowView(
            row: folder,
            owner: row.owner,
            appPath: viewModel.appIconPath(for: row.owner),
            title: ScanDashboardViewModel.rowTitle(row),
            subtitle: viewModel.rowSubtitle(row),
            sizeText: viewModel.formattedFolderSize(folder),
            selectionState: viewModel.folderSelectionState(folder),
            canReveal: viewModel.canReveal(path: row.record.folderPath),
            reviewHelp: row.record.riskLevel == .review ? ScanDashboardViewModel.reviewHelp(row.group) : nil,
            actions: viewModel.rowActions(folderId: row.id),
            onToggle: { viewModel.toggleFolder(folder) },
            onReveal: { viewModel.revealInFinder(path: row.record.folderPath) }
        )
    }

    private func moreButton(_ left: Int, isSmall: Bool) -> some View {
        let list = CleanRowList(group: section.group, isSmall: isSmall)
        return Button(ScanDashboardViewModel.showMoreTitle(left: left)) { viewModel.showMoreRows(of: list) }
            .buttonStyle(.borderless)
            .font(scale.caption)
            .foregroundStyle(AppTheme.accentText)
            .accessibilityLabel(ScanDashboardViewModel.showMoreLabel(left: left, of: list))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 30)
            .padding(.vertical, 4)
    }

    static func iconStyle(_ group: CleanCategory) -> (symbol: String, tint: Color) {
        switch group {
        case .appCaches: return ("tray.full.fill", AppTheme.accent)
        case .communication: return ("message.fill", AppTheme.accent)
        case .developerTools: return ("hammer.fill", AppTheme.accent)
        case .projects: return ("folder.fill", AppTheme.accent)
        case .aiTools: return ("brain.head.profile", AppTheme.accent)
        case .siteData: return ("globe", AppTheme.warning)
        case .oldVersions: return ("archivebox.fill", AppTheme.warning)
        case .system: return ("applelogo", AppTheme.textSecondary)
        case .sizeOnly: return ("ruler", AppTheme.textTertiary)
        }
    }

    static func groupIcon(_ group: CleanCategory, scale: DisplayScale) -> some View {
        let (symbol, tint) = iconStyle(group)
        return Image(systemName: symbol)
            .font(scale.font(14, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 22)
    }
}
