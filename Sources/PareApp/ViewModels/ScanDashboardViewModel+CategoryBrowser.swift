import PareCore

// MARK: - Category browser (folder-only)

extension ScanDashboardViewModel {
    func folderRows(for category: ScanCategory) -> [CategoryFolderRow] {
        categoryFolderRows[category] ?? []
    }

    func toolGroups(for category: ScanCategory) -> [CategoryToolGroup] {
        categoryToolGroups[category] ?? []
    }

    /// Categories that show tool children first (owner names).
    func usesToolGrouping(for category: ScanCategory) -> Bool {
        switch category {
        case .developerPackageCaches, .browserCaches, .aiToolCaches, .userCaches:
            return true
        default:
            // Use tool groups when we already built 2+ named tools for this category.
            return (categoryToolGroups[category]?.count ?? 0) >= 2
        }
    }

    func folderRows(for group: CategoryToolGroup) -> [CategoryFolderRow] {
        let rows = categoryFolderRows[group.category] ?? []
        return rows.filter { group.folderIds.contains($0.id) }
            .sorted { $0.totalBytes > $1.totalBytes }
    }

    /// The 40 largest findings; hot labelling covers every finding, not just these.
    var largestItems: [FindingItem] {
        Array(topFindings.prefix(40))
    }

    /// Largest reclaimable findings by size, then ordered SAFE group → REVIEW group
    /// (each group still size-sorted) so both risk tiers appear when they make the cut.
    nonisolated static func largestItemsSorted(from findings: [ScanFinding], limit: Int) -> [FindingItem] {
        ScanReportPresenter.largestItems(from: findings, limit: limit)
            .map(FindingItem.init(finding:))
    }

    var deviceBackupFindings: [FindingItem] {
        latestFindingsSnapshot
            .filter { $0.category == .deviceBackups }
            .sorted { $0.sizeBytes > $1.sizeBytes }
            .map(FindingItem.init)
    }
}
