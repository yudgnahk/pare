import Foundation
import PareCore

/// Owner filter chip: one per app, plus one shared chip each for projects and developer tools.
struct OwnerChip: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    /// Icon source; projects and tools use a stand-in owner for their shared symbol.
    let owner: FolderOwner
    /// Reclaimable bytes (size-only rows excluded, as from every total).
    let bytes: Int64
}

// MARK: - Clean list (categories, owner filter, headers, row copy)

extension ScanDashboardViewModel {
    nonisolated static let primaryChipCount = 6
    nonisolated static let projectsChipId = "projects"
    nonisolated static let toolsChipId = "tools"

    var primaryChips: [OwnerChip] { Array(ownerChips.prefix(Self.primaryChipCount)) }
    var moreChips: [OwnerChip] { Array(ownerChips.dropFirst(Self.primaryChipCount)) }
    var allChipBytes: Int64 { ownerChips.reduce(0) { $0 + $1.bytes } }

    nonisolated static func chipId(for owner: FolderOwner) -> String {
        switch owner.kind {
        case .project: return projectsChipId
        case .tool: return toolsChipId
        case .app, .macOS, .other: return owner.key
        }
    }

    nonisolated static func makeChips(from rows: [CleanRow]) -> [OwnerChip] {
        var bytes: [String: Int64] = [:]
        var owners: [String: FolderOwner] = [:]
        for row in rows {
            let id = chipId(for: row.owner)
            owners[id] = owners[id] ?? chipOwner(id: id, row.owner)
            bytes[id, default: 0] += row.group == .sizeOnly ? 0 : row.record.bytes
        }
        return owners.map { id, owner in
            OwnerChip(id: id, title: owner.displayName, owner: owner, bytes: bytes[id] ?? 0)
        }
        .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.title < $1.title }
    }

    private nonisolated static func chipOwner(id: String, _ owner: FolderOwner) -> FolderOwner {
        switch id {
        case projectsChipId: return FolderOwner(kind: .project, key: id, displayName: "Projects")
        case toolsChipId: return FolderOwner(kind: .tool, key: id, displayName: "Other dev tools")
        default: return owner
        }
    }

    // MARK: Category header

    func cleanSelectionState(_ section: CleanSection) -> CategorySelectState {
        selection.selectionState(of: section.safeFolderIds)
    }

    func smallRowsSelectionState(_ section: CleanSection) -> CategorySelectState {
        selection.selectionState(of: section.smallSafeFolderIds)
    }

    /// `selected / total` over the visible rows; size-only shows its total alone.
    func cleanSizeText(_ section: CleanSection) -> String {
        let total = ScanReportPresenter.formatFindingSize(bytes: section.totalBytes, isComplete: !section.hasPartialSize)
        guard section.group.isSelectable else { return total }
        return Self.selectedOfTotal(selected: selection.selectedBytes(inFolders: section.folderIds), total: total)
    }

    /// `2.23 GB / 5.68 GB`; nothing selected reads `0 / 5.68 GB`, not the formatter's "Zero KB".
    static func selectedOfTotal(selected: Int64, total: String) -> String {
        "\(selected > 0 ? ScanReportPresenter.formatBytes(selected) : "0") / \(total)"
    }

    func cleanSelectHelp(_ section: CleanSection) -> String {
        if section.group == .sizeOnly { return "Pare won't clean these" }
        guard section.isSelectable else { return "Review items: tick one by one" }
        return groupHoldReason(safeFolderIds: section.safeFolderIds) ?? "Select safe folders"
    }

    static func cleanTitle(_ category: CleanCategory) -> String {
        switch category {
        case .appCaches: return "App caches & logs"
        case .communication: return "Communication"
        case .developerTools: return "Developer tools"
        case .projects: return "Projects"
        case .aiTools: return "AI tools"
        case .siteData: return "Site data"
        case .oldVersions: return "Old versions & leftovers"
        case .system: return "System"
        case .sizeOnly: return "Size only"
        }
    }

    static func cleanSubtitle(_ category: CleanCategory) -> String {
        switch category {
        case .appCaches: return "Apps rebuild these."
        case .communication: return "Old media downloads again."
        case .developerTools: return "Next build is slower."
        case .projects: return "Build output and dependencies."
        case .aiTools: return "Chats and models stay."
        case .siteData: return "May sign you out."
        case .oldVersions: return "Check before removing."
        case .system: return "macOS caches, logs, temp files."
        case .sizeOnly: return "Pare won't clean these."
        }
    }

    static func cleanSubtitleHelp(_ category: CleanCategory) -> String? {
        switch category {
        case .appCaches: return "Rebuilt by each app. Sign-ins and history stay."
        case .communication: return "Chat app caches."
        case .developerTools: return "Package and build caches."
        case .projects: return "Build output and dependencies in your projects."
        case .aiTools: return "AI app caches. Chats, projects and models stay."
        case .siteData: return "Website data such as Local Storage."
        case .oldVersions: return "Older app versions, backups and installers."
        case .system, .sizeOnly: return nil
        }
    }

    static func smallRowsTitle(_ count: Int) -> String {
        count == 1 ? "1 small item" : "\(count) small items"
    }

    // MARK: Expansion (every category starts collapsed; the user's choice holds for the session)

    func isCleanExpanded(_ group: CleanCategory) -> Bool {
        selection.flippedCleanCategories.contains(Self.expansionId(group))
    }

    func isSmallRowsExpanded(_ group: CleanCategory) -> Bool {
        selection.expandedToolGroups.contains(Self.smallRowsId(group))
    }

    func toggleSmallRowsExpanded(_ group: CleanCategory) {
        toggleExpandedGroup(Self.smallRowsId(group))
    }

    static func expansionId(_ group: CleanCategory) -> String { "clean|\(group.rawValue)" }
    private static func smallRowsId(_ group: CleanCategory) -> String { "clean-small|\(group.rawValue)" }

    // MARK: Rows

    /// The selection-facing folder row; size-only rows are never selectable.
    nonisolated static func folderRow(_ row: CleanRow) -> CategoryFolderRow {
        let record = row.record
        return CategoryFolderRow(
            id: record.id, folderPath: record.folderPath, displayPath: FolderRollup.abbreviatePath(record.folderPath),
            totalBytes: record.bytes, itemCount: record.itemCount, riskLevel: record.riskLevel,
            isSelectable: row.isSelectable, toolName: row.owner.displayName, hasPartialSize: record.hasPartialSize
        )
    }

    /// `Chrome · cache`, `shop · .next`; an unknown owner is named by its folder.
    nonisolated static func rowTitle(_ row: CleanRow) -> String {
        if let relative = row.projectRelativePath { return "\(row.owner.displayName) · \(relative)" }
        let name = row.owner.kind == .other
            ? URL(fileURLWithPath: row.record.folderPath).lastPathComponent
            : row.owner.displayName
        return "\(name) · \(rowKind(row))"
    }

    private nonisolated static func rowKind(_ row: CleanRow) -> String {
        let path = row.record.folderPath
        if row.record.category == .browserCaches { return row.group == .siteData ? "site data" : "cache" }
        guard ScanPolicy.xcodeOnlyCopyNote(forPath: path) != nil else {
            return CategoryStyle.kindLabel(for: row.record.category, risk: row.record.riskLevel)
        }
        return ScanPolicy.isInXcodeArchives(URL(fileURLWithPath: path)) ? "app archive" : "unknown folder"
    }

    /// `~/path`, then why an Xcode folder may be the only copy or why the row is held, else its project activity when known.
    func rowSubtitle(_ row: CleanRow) -> String {
        let parts = [
            FolderRollup.abbreviatePath(row.record.folderPath),
            ScanPolicy.xcodeOnlyCopyNote(forPath: row.record.folderPath)
                ?? holdReason(forFolderId: row.id) ?? projectActivityText(for: row.owner),
        ]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    /// Tooltip of the Review tag; only site data can sign the user out.
    nonisolated static func reviewHelp(_ group: CleanCategory) -> String {
        "Starts unticked. " + (group == .siteData ? "May sign you out." : "Check it first.")
    }

    func appIconPath(for owner: FolderOwner) -> String? {
        appIconPathByOwnerKey[owner.key]
    }

    // MARK: Hero

    /// Safe rows the scan found but bulk cleans leave out (written to or edited recently).
    var heldSafeCount: Int { max(foundCandidateStats.safeCount - candidateStats.safeCount, 0) }

    /// `of 10.88 GB found · 6.76 GB safe · 4.12 GB needs review · 30 held back`; zero parts are left out.
    var heroSummaryLine: String {
        Self.heroSummaryLine(stats: foundCandidateStats, heldCount: heldSafeCount, isPartial: isTotalSizePartial)
    }

    static func heroSummaryLine(stats: CandidateStats, heldCount: Int, isPartial: Bool) -> String {
        let format = ScanReportPresenter.formatBytes
        var parts = ["of \(isPartial ? "≥ " : "")\(format(stats.deepBytes)) found"]
        if stats.safeBytes > 0 { parts.append("\(format(stats.safeBytes)) safe") }
        if stats.reviewBytes > 0 { parts.append("\(format(stats.reviewBytes)) needs review") }
        if heldCount > 0 {
            parts.append("\(heldCount) held back")
        }
        return parts.joined(separator: " · ")
    }

    var heroSummaryHelp: String {
        heldSafeCount > 0 ? "Held back: used or edited in the last \(CacheActivityClassifier.defaultHotDays) days." : ""
    }
}
