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

/// The action bar's count of ticks the owner filter hides.
struct OutsideFilterNote: Equatable {
    let title: String
    let accessibilityLabel: String
}

// MARK: - Clean list (categories, owner filter, headers, row copy)

extension ScanDashboardViewModel {
    nonisolated static let projectsChipId = "projects"
    nonisolated static let toolsChipId = "tools"
    /// Not an owner key: the unknown owner's `other` is one of the ids this chip covers.
    nonisolated static let otherChipId = "folded"

    /// The big owners, largest first; empty hides the bar.
    var chips: [OwnerChip] {
        chipFolding.bigIds.compactMap { id in ownerChips.first { $0.id == id } }
    }

    /// Every owner without a chip of its own, unknown folders included; always last.
    var otherChip: OwnerChip? {
        guard showsOwnerChips, !chipFolding.foldedIds.isEmpty else { return nil }
        return OwnerChip(id: Self.otherChipId, title: "Other", owner: .other, bytes: chipFolding.otherBytes)
    }

    var showsOwnerChips: Bool { !chipFolding.bigIds.isEmpty }
    var allChipBytes: Int64 { ownerChips.reduce(0) { $0 + $1.bytes } }

    nonisolated static func folding(of chips: [OwnerChip]) -> OwnerChipFolding {
        OwnerChipFolding.fold(chips.map {
            OwnerChipTotal(id: $0.id, title: $0.title, bytes: $0.bytes, isUnknownOwner: $0.owner.kind == .other)
        })
    }

    /// The filter a chip id stands for now: a folded owner reads as Other, a missing one or a hidden bar as All.
    func resolvedOwnerFilter(_ id: String?) -> String? {
        guard let id, showsOwnerChips else { return nil }
        if chipFolding.bigIds.contains(id) { return id }
        return id == Self.otherChipId || chipFolding.foldedIds.contains(id) ? otherChip?.id : nil
    }

    func isRow(_ row: CleanRow, shownUnder filter: String) -> Bool {
        let id = Self.chipId(for: row.owner)
        return filter == Self.otherChipId ? chipFolding.foldedIds.contains(id) : id == filter
    }

    /// Tooltip of `Other`: `24 apps under 440 MB each, and folders with no known owner`.
    nonisolated static func otherChipHelp(_ folding: OwnerChipFolding) -> String {
        let known: String?
        switch folding.foldedKnownCount {
        case 0: known = nil
        case 1: known = folding.singleFoldedTitle ?? "1 app"
        default: known = "\(folding.foldedKnownCount) apps \(foldedSizeBound(folding)) each"
        }
        guard let known else { return "Folders with no known owner" }
        if folding.hasUnknownOwner { return "\(known), and folders with no known owner" }
        return folding.foldedKnownCount == 1 ? "\(known) only" : known
    }

    /// The cap of big chips can fold an owner above the line, so "under" would be wrong there.
    private nonisolated static func foldedSizeBound(_ folding: OwnerChipFolding) -> String {
        folding.largestFoldedKnownBytes < folding.lineBytes
            ? "under \(ScanReportPresenter.formatBytes(folding.lineBytes))"
            : "up to \(ScanReportPresenter.formatBytes(folding.largestFoldedKnownBytes))"
    }

    /// VoiceOver's last part for `Other`: `24 apps and unknown folders`.
    nonisolated static func otherChipContents(_ folding: OwnerChipFolding) -> String {
        let count = folding.foldedKnownCount
        guard count > 0 else { return "unknown folders" }
        return (count == 1 ? "1 app" : "\(count) apps") + (folding.hasUnknownOwner ? " and unknown folders" : "")
    }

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
        case toolsChipId: return FolderOwner(kind: .tool, key: id, displayName: "Dev tools")
        default: return owner
        }
    }

    // MARK: Category header

    /// Partial whenever anything in the section is left out, Review rows included.
    func cleanSelectionState(_ section: CleanSection) -> CategorySelectState {
        selection.selectionState(of: section.folderIds)
    }

    func smallRowsSelectionState(_ section: CleanSection) -> CategorySelectState {
        selection.selectionState(of: section.smallFolderIds)
    }

    /// False when a click would do nothing: nothing ticked, and no safe row a bulk tick may take.
    func canToggleCleanSection(_ section: CleanSection) -> Bool {
        cleanSelectionState(section) != .none || !selection.clearsOnToggle(safeFolderIds: section.safeFolderIds)
    }

    func canToggleSmallRows(_ section: CleanSection) -> Bool {
        smallRowsSelectionState(section) != .none || !selection.clearsOnToggle(safeFolderIds: section.smallSafeFolderIds)
    }

    /// The total; `346 MB of 7.6 GB` while only part of the section is ticked.
    func cleanSizeText(_ section: CleanSection) -> String {
        let total = ScanReportPresenter.formatFindingSize(bytes: section.totalBytes, isComplete: !section.hasPartialSize)
        guard section.group.isSelectable, cleanSelectionState(section) == .partial else { return total }
        let selected = selection.selectedPart(inFolders: section.folderIds).bytes
        return selected > 0 ? "\(ScanReportPresenter.formatBytes(selected)) of \(total)" : total
    }

    /// The header's size for VoiceOver, which says what is selected even when one number is shown.
    func cleanSpokenSize(_ section: CleanSection) -> String {
        let text = cleanSizeText(section)
        guard section.group.isSelectable else { return text }
        switch cleanSelectionState(section) {
        case .all: return "\(text), all selected"
        case .none: return "\(text), nothing selected"
        case .partial: return "\(text) selected"
        }
    }

    func cleanSelectHelp(safeFolderIds: Set<String>) -> String {
        selection.clearsOnToggle(safeFolderIds: safeFolderIds) ? "Untick all" : "Select safe folders"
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

    /// Only the categories that warn keep their line on screen.
    static func cleanVisibleSubtitle(_ category: CleanCategory) -> String? {
        switch category {
        case .siteData, .oldVersions, .sizeOnly: return cleanSubtitle(category)
        case .appCaches, .communication, .developerTools, .projects, .aiTools, .system: return nil
        }
    }

    /// The header's tooltip and accessibility hint: every line the header does not show.
    static func cleanHeaderHelp(_ category: CleanCategory) -> String? {
        let hidden = cleanVisibleSubtitle(category) == nil ? cleanSubtitle(category) : nil
        let lines = [hidden, cleanSubtitleHelp(category)].compactMap { $0 }
        // Some help lines only repeat the short one.
        let kept = lines.count == 2 && lines[1].hasPrefix(lines[0].dropLast()) ? [lines[1]] : lines
        return kept.isEmpty ? nil : kept.joined(separator: "\n")
    }

    static func smallRowsTitle(_ count: Int) -> String {
        count == 1 ? "1 small item" : "\(count) small items"
    }

    /// `Show 100 more`, or the smaller rest.
    static func showMoreTitle(left: Int) -> String { "Show \(min(left, CleanListing.defaultMaxRowsShown)) more" }

    /// VoiceOver's name of that button, with the list it belongs to and all that is left.
    static func showMoreLabel(left: Int, of list: CleanRowList) -> String {
        "\(showMoreTitle(left: left)) of \(left) \(list.isSmall ? "small items" : "rows") left in \(cleanTitle(list.group))"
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

    nonisolated static func sharedProjectTitles(of rows: [CleanRow]) -> Set<String> {
        let titles = rows.filter { $0.group == .projects }.map(rowTitle)
        return Set(Dictionary(grouping: titles, by: { $0 }).filter { $0.value.count > 1 }.keys)
    }

    /// `~/path`, then why an Xcode folder may be the only copy or why the row is held, else its project activity when known.
    /// A project row leaves the path to its tooltip unless another has the same title; a held folder always does, so its reason is never cut.
    func rowSubtitle(_ row: CleanRow) -> String {
        if let note = row.record.reportOnlyInside { return note.text }
        let showsPath = row.group != .projects || sharedProjectTitles.contains(Self.rowTitle(row))
        let parts = [
            showsPath ? FolderRollup.abbreviatePath(row.record.folderPath) : nil,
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

    // MARK: Hero and action bar

    /// `5.31 GB more to review`: Review items not ticked yet; nil when there are none.
    var heroReviewLine: String? {
        let bytes = foundCandidateStats.reviewBytes - selection.selectedReviewBytes
        guard bytes > 0 else { return nil }
        let size = (isTotalSizePartial ? "≥ " : "") + ScanReportPresenter.formatBytes(bytes)
        return "\(size) \(selectedCandidatesCount > 0 ? "more " : "")to review"
    }

    /// The category the review line opens: the one with the most Review bytes still unticked.
    var reviewTargetCategory: CleanCategory? {
        Self.reviewTarget(rows: cleanRows) { selection.selectionState(of: [$0.id]) == .all }
    }

    /// Tooltip of the review line.
    var heroReviewHelp: String {
        reviewTargetCategory.map { "Shows \(Self.cleanTitle($0)). Ticks nothing." } ?? "Shows the list. Ticks nothing."
    }

    /// Largest unticked Review total wins, then category order; ticked rows count only when nothing else is left.
    nonisolated static func reviewTarget(rows: [CleanRow], isTicked: (CleanRow) -> Bool) -> CleanCategory? {
        let review = rows.filter { $0.isSelectable && $0.record.riskLevel == .review }
        let open = review.filter { !isTicked($0) }
        let totals = Dictionary(grouping: open.isEmpty ? review : open, by: \.group)
            .mapValues { $0.reduce(Int64(0)) { $0 + $1.record.bytes } }
        return totals.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    /// Opens the target category, its fold row when its Review rows are all small, and drops a chip that hides them.
    /// Changes no tick.
    func openReviewTarget() -> CleanCategory? {
        guard let group = reviewTargetCategory else { return nil }
        let isReview: (CleanRow) -> Bool = { $0.group == group && $0.record.riskLevel == .review }
        if let filter = ownerFilter, !cleanRows.contains(where: { isReview($0) && isRow($0, shownUnder: filter) }) {
            setOwnerFilter(nil)
        }
        if !isCleanExpanded(group) { toggleCleanExpanded(group) }
        let section = cleanSections.first { $0.group == group }
        if let section, !section.rows.contains(where: isReview), section.smallRows.contains(where: isReview),
           !isSmallRowsExpanded(group) {
            toggleSmallRowsExpanded(group)
        }
        return group
    }

    /// Replaces the big number when nothing is ticked.
    var heroEmptyTitle: String {
        foundCandidateStats.cleanableCount == 0 ? "Nothing to clean" : "Nothing selected"
    }

    /// Ticked items the active owner chip hides; a clean still takes them.
    var hiddenSelectedCount: Int {
        guard ownerFilter != nil else { return 0 }
        let visible = cleanSections.reduce(into: Set<String>()) { $0.formUnion($1.folderIds) }
        return max(0, selectedCandidatesCount - selection.selectedPart(inFolders: visible).count)
    }

    var selectionTitle: String {
        selectedCandidatesCount > 0 ? "\(selectedCandidatesCount) selected" : "Nothing selected"
    }

    /// `15 outside Projects`, the action bar's way back to `All`; nil while no tick is hidden.
    var outsideFilterNote: OutsideFilterNote? {
        let count = hiddenSelectedCount
        guard count > 0, let filter = ownerFilterTitle else { return nil }
        let items = count == 1 ? "item is" : "items are"
        return OutsideFilterNote(
            title: "\(count) outside \(filter)",
            accessibilityLabel: "Show all, \(count) selected \(items) outside \(filter)"
        )
    }

    private var ownerFilterTitle: String? {
        guard let ownerFilter else { return nil }
        return ownerFilter == Self.otherChipId ? otherChip?.title : chips.first { $0.id == ownerFilter }?.title
    }
}
