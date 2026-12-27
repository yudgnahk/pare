import Foundation
import PareCore

enum CategorySelectState: Equatable {
    case none, partial, all
}

/// Selection state of the scan dashboard; a value type so each mutation publishes exactly once.
struct ScanSelectionModel {
    /// Folder-level selection (dozens of ids — never tens of thousands of file paths).
    private(set) var selectedFolderIds: Set<String> = []
    /// Individual paths: hot members the user ticked on their own row (small).
    private(set) var selectedPaths: Set<String> = []
    /// Cached selection totals from folder meta + individual paths.
    private(set) var selectedCount: Int = 0
    private(set) var selectedBytes: Int64 = 0
    private(set) var selectedReviewCount: Int = 0
    private(set) var selectedReviewBytes: Int64 = 0
    /// The part of the selection the engine would delete for good.
    private(set) var selectedPermanent = CleanupRouteTotals.Part.zero
    /// Selected paths that were written to recently, for the Review.
    private(set) var selectedHotCount: Int = 0
    /// Paths labelled hot this scan: folder coverage and bulk actions skip them, only their own row ticks them.
    private(set) var hotPaths: Set<String> = []

    /// Expanded categories in Browse by category (folder list only — no per-file children).
    var expandedCategories: Set<String> = []
    /// Expanded tool groups (e.g. Developer Package Caches → JetBrains).
    var expandedToolGroups: Set<String> = []
    /// Clean categories the user flipped from their default (collapsed, for the session).
    var flippedCleanCategories: Set<String> = []
    /// Rows drawn in a list opened past the first step; gone with the next scan.
    var shownRowCounts: [CleanRowList: Int] = [:]

    /// Per-path size/risk for individual selections (rebuilt per scan).
    struct PathMeta: Sendable {
        let bytes: Int64
        let riskLevel: RiskLevel
    }

    // Aggregate-derived context (rebuilt per scan / exclusion).
    private(set) var folderIdByPath: [String: String] = [:]
    private var metaByFolderId: [String: FolderMeta] = [:]
    private var safeFolderIds: Set<String> = []
    private var safeFolderIdsByCategory: [ScanCategory: Set<String>] = [:]
    private var pathMetaByPath: [String: PathMeta] = [:]
    private var hotPathsByFolderId: [String: Set<String>] = [:]
    private var permanentPaths: Set<String> = []
    private var permanentPathsByFolderId: [String: Set<String>] = [:]
    /// Rows the user clicked this scan; a label arriving later keeps their choice.
    private var touchedPaths: Set<String> = []
    private var touchedFolderIds: Set<String> = []

    // MARK: - Context lifecycle

    /// Swaps in a fresh aggregate and selects all safe folders, or keeps what is left of the old selection.
    mutating func updateContext(
        aggregate: FolderAggregate,
        findingsByPath: [String: ScanFinding],
        permanentPaths: Set<String> = [],
        resetToSafeSelection: Bool
    ) {
        folderIdByPath = aggregate.folderIdByPath
        metaByFolderId = aggregate.metaByFolderId
        safeFolderIds = aggregate.safeFolderIds
        safeFolderIdsByCategory = aggregate.safeFolderIdsByCategory
        pathMetaByPath = findingsByPath.mapValues {
            PathMeta(bytes: $0.sizeBytes, riskLevel: $0.riskLevel)
        }
        self.permanentPaths = permanentPaths.filter { pathMetaByPath[$0] != nil }
        permanentPathsByFolderId = Dictionary(
            grouping: self.permanentPaths.filter { folderIdByPath[$0] != nil }, by: { folderIdByPath[$0] ?? "" }
        ).mapValues { Set($0) }
        if resetToSafeSelection {
            // Default: all SAFE *folders* (dozens of ids) — never 25k file paths.
            selectedFolderIds = aggregate.safeFolderIds
            selectedPaths = []
            hotPaths = []
            touchedPaths = []
            touchedFolderIds = []
        } else {
            selectedFolderIds = selectedFolderIds.intersection(Set(metaByFolderId.keys))
            selectedPaths = Set(selectedPaths.filter { pathMetaByPath[$0] != nil })
            hotPaths = hotPaths.filter { pathMetaByPath[$0] != nil }
            touchedPaths = touchedPaths.filter { pathMetaByPath[$0] != nil }
            touchedFolderIds = touchedFolderIds.intersection(Set(metaByFolderId.keys))
        }
        rebuildHotIndex()
        recomputeMetrics()
    }

    /// Unticks newly hot rows the user has not clicked; a clicked row keeps whatever the user chose.
    mutating func applyHotPaths(_ paths: Set<String>) {
        let known = paths.filter { pathMetaByPath[$0] != nil }
        for path in known.subtracting(hotPaths) {
            if isTouched(path), isSelected(path: path) {
                selectedPaths.insert(path)
            } else if !isTouched(path) {
                selectedPaths.remove(path)
            }
        }
        hotPaths.formUnion(known)
        rebuildHotIndex()
        recomputeMetrics()
    }

    // MARK: - Queries

    func isSelected(path: String) -> Bool {
        if selectedPaths.contains(path) { return true }
        if !hotPaths.contains(path), let folderId = folderIdByPath[path], selectedFolderIds.contains(folderId) {
            return true
        }
        return false
    }

    /// The selection split by how the engine would remove it.
    var selectedTotals: CleanupRouteTotals {
        CleanupRouteTotals(
            permanent: selectedPermanent,
            trash: .init(
                count: max(0, selectedCount - selectedPermanent.count),
                bytes: max(0, selectedBytes - selectedPermanent.bytes)
            )
        )
    }

    func isSelectable(path: String) -> Bool {
        guard let meta = pathMetaByPath[path] else { return false }
        return meta.riskLevel != .advanced
    }

    func riskLevel(for path: String) -> RiskLevel? {
        pathMetaByPath[path]?.riskLevel
    }

    func folderSelectionState(_ row: CategoryFolderRow) -> CategorySelectState {
        guard row.isSelectable else { return .none }
        return folderState(row.id)
    }

    /// Tri-state over an arbitrary folder-id set (tool group or category); an unticked hot row keeps it below `.all`.
    func selectionState(of folderIds: Set<String>) -> CategorySelectState {
        let states = Set(folderIds.map(folderState))
        if states.isEmpty || states == [.none] { return .none }
        return states == [.all] ? .all : .partial
    }

    func safeFolderIds(in category: ScanCategory) -> Set<String> {
        safeFolderIdsByCategory[category] ?? []
    }

    /// What a clean of the selection would take inside these folders; same rules as `selectedCount` and `selectedBytes`.
    func selectedPart(inFolders folderIds: Set<String>) -> (count: Int, bytes: Int64) {
        var count = 0
        var bytes: Int64 = 0
        for id in folderIds where selectedFolderIds.contains(id) {
            guard let meta = metaByFolderId[id] else { continue }
            let hot = (hotPathsByFolderId[id] ?? []).compactMap { pathMetaByPath[$0] }
            count += meta.itemCount - hot.count
            bytes += meta.bytes - hot.reduce(0) { $0 + $1.bytes }
        }
        for path in selectedPaths {
            guard let folderId = folderIdByPath[path], folderIds.contains(folderId) else { continue }
            if !hotPaths.contains(path), selectedFolderIds.contains(folderId) { continue }
            guard let meta = pathMetaByPath[path], meta.riskLevel != .advanced else { continue }
            count += 1
            bytes += meta.bytes
        }
        return (count, bytes)
    }

    /// Whether the next click on a group checkbox clears it: the rows it may tick are all ticked, or there are none.
    func clearsOnToggle(bulkFolderIds ids: Set<String>) -> Bool {
        bulkFolderIds(ids).isSubset(of: selectedFolderIds)
    }

    /// Whether something in the group stays unticked once `ids` are ticked, held members of a ticked folder included.
    func leavesRowsOut(ticking ids: Set<String>, of allFolderIds: Set<String>) -> Bool {
        allFolderIds.contains { id in
            let isTakenWhole = ids.contains(id) && hotPaths(inFolder: id).isEmpty
            return !isTakenWhole && folderState(id) != .all
        }
    }

    // MARK: - Mutations

    /// Single-path toggle. Never materializes folder children into `selectedPaths`.
    mutating func togglePath(_ path: String) {
        guard isSelectable(path: path) else { return }
        touchedPaths.insert(path)
        // If this path is covered by a selected folder, deselect the folder (O(1)).
        if !hotPaths.contains(path), let folderId = folderIdByPath[path], selectedFolderIds.contains(folderId) {
            selectedFolderIds.remove(folderId)
            recomputeMetrics()
            return
        }
        if selectedPaths.contains(path) {
            selectedPaths.remove(path)
        } else {
            selectedPaths.insert(path)
        }
        recomputeMetrics()
    }

    /// Toggle one rolled-up folder — O(1) set membership, no path expansion.
    /// A row whose members are all hot is itself the hot row, so ticking it ticks them; otherwise hot members stay out.
    mutating func toggleFolder(_ row: CategoryFolderRow) {
        guard row.isSelectable else { return }
        touchedFolderIds.insert(row.id)
        let hot = hotPathsByFolderId[row.id] ?? []
        if isFullyHot(row.id) {
            if hot.isSubset(of: selectedPaths) {
                selectedPaths.subtract(hot)
            } else {
                selectedPaths.formUnion(hot)
            }
        } else if selectedFolderIds.contains(row.id) {
            selectedFolderIds.remove(row.id)
            selectedPaths.subtract(hot)
        } else {
            selectedFolderIds.insert(row.id)
        }
        recomputeMetrics()
    }

    /// Ticks or unticks a partly hot folder's hot members together; only this row's own menu calls it.
    mutating func toggleHotMembers(inFolder folderId: String) {
        let hot = (hotPathsByFolderId[folderId] ?? []).filter(isSelectable(path:))
        guard !hot.isEmpty else { return }
        touchedPaths.formUnion(hot)
        if hot.isSubset(of: selectedPaths) {
            selectedPaths.subtract(hot)
        } else {
            selectedPaths.formUnion(hot)
        }
        recomputeMetrics()
    }

    /// Toggle a whole folder-id set: every non-hot folder ticked → subtract (hot too), otherwise → union; never ticks a hot path.
    mutating func toggleFolderIds(_ folderIds: Set<String>) {
        let bulk = bulkFolderIds(folderIds)
        if bulk.isSubset(of: selectedFolderIds) {
            selectedFolderIds.subtract(bulk)
            for id in folderIds { selectedPaths.subtract(hotPathsByFolderId[id] ?? []) }
        } else {
            selectedFolderIds.formUnion(bulk)
        }
        recomputeMetrics()
    }

    /// Ticks the rows the caller offers; once they are ticked, or when there are none, clears the whole group, held rows too.
    /// No row it ticks counts as clicked by the user, so a label that lands later still unticks it.
    mutating func toggleGroup(bulkFolderIds ids: Set<String>, allFolderIds: Set<String>) {
        if clearsOnToggle(bulkFolderIds: ids) {
            selectedFolderIds.subtract(allFolderIds)
            selectedPaths = selectedPaths.filter { path in !(folderIdByPath[path].map(allFolderIds.contains) ?? false) }
            recomputeMetrics()
        } else {
            addFolders(ids)
        }
    }

    mutating func selectAllSafe() {
        selectedFolderIds = bulkFolderIds(safeFolderIds)
        // Drop individual paths that are already covered by safe folders.
        selectedPaths = Set(selectedPaths.filter { path in
            guard !hotPaths.contains(path), let fid = folderIdByPath[path] else { return true }
            return !selectedFolderIds.contains(fid)
        })
        recomputeMetrics()
    }

    /// Paths a clean of the current selection would touch; folders expand without their hot members.
    func selectedFindingPaths(pathsByFolderId: [String: [String]]) -> Set<String> {
        var paths = Set<String>()
        for id in selectedFolderIds {
            if let members = pathsByFolderId[id] { paths.formUnion(members) }
        }
        paths.subtract(hotPaths)
        return paths.union(selectedPaths)
    }

    mutating func clear() {
        selectedFolderIds = []
        selectedPaths = []
        selectedCount = 0
        selectedBytes = 0
        selectedReviewCount = 0
        selectedReviewBytes = 0
        selectedHotCount = 0
        selectedPermanent = .zero
    }

    mutating func removePath(_ path: String) {
        selectedPaths.remove(path)
    }

    // MARK: - Review picks

    /// Ticks a pick's or section's folders without their held members; a row it ticks no longer counts as clicked by the user.
    mutating func addFolders(_ folderIds: Set<String>) {
        let added = addableFolderIds(folderIds)
        guard !added.isEmpty else { return }
        selectedFolderIds.formUnion(added)
        touchedFolderIds.subtract(added)
        touchedPaths = touchedPaths.filter { path in
            hotPaths.contains(path) || !(folderIdByPath[path].map(added.contains) ?? false)
        }
        recomputeMetrics()
    }

    /// Unticks what `addFolders` can tick in these folders; held members the user ticked stay.
    mutating func removeFolders(_ folderIds: Set<String>) {
        let bulk = bulkFolderIds(folderIds)
        selectedFolderIds.subtract(bulk)
        selectedPaths = selectedPaths.filter { path in
            hotPaths.contains(path) || !(folderIdByPath[path].map(bulk.contains) ?? false)
        }
        recomputeMetrics()
    }

    /// What `removeFolders` takes away once a pick is ticked: its folders without their held members.
    func pickTotal(_ folderIds: Set<String>) -> (count: Int, bytes: Int64) {
        var count = 0
        var bytes: Int64 = 0
        for id in bulkFolderIds(folderIds) {
            guard let meta = metaByFolderId[id] else { continue }
            let hot = (hotPathsByFolderId[id] ?? []).compactMap { pathMetaByPath[$0] }
            count += meta.itemCount - hot.count
            bytes += meta.bytes - hot.reduce(0) { $0 + $1.bytes }
        }
        return (count, bytes)
    }

    /// What `addFolders` would add to `selectedCount` and `selectedBytes`; same rules as `recomputeMetrics`.
    func addable(_ folderIds: Set<String>) -> (count: Int, bytes: Int64) {
        let added = addableFolderIds(folderIds)
        var (count, bytes) = pickTotal(added)
        // A member ticked on its own is counted already.
        for path in selectedPaths where !hotPaths.contains(path) {
            guard let id = folderIdByPath[path], added.contains(id) else { continue }
            guard let meta = pathMetaByPath[path], meta.riskLevel != .advanced else { continue }
            count -= 1
            bytes -= meta.bytes
        }
        return (count, bytes)
    }

    private func addableFolderIds(_ folderIds: Set<String>) -> Set<String> {
        bulkFolderIds(folderIds).filter { metaByFolderId[$0] != nil && !selectedFolderIds.contains($0) }
    }

    // MARK: - Private

    private func isTouched(_ path: String) -> Bool {
        if touchedPaths.contains(path) { return true }
        return folderIdByPath[path].map(touchedFolderIds.contains) ?? false
    }

    private func folderState(_ folderId: String) -> CategorySelectState {
        let hot = hotPathsByFolderId[folderId] ?? []
        let hotSelected = hot.intersection(selectedPaths).count
        if isFullyHot(folderId) {
            if hotSelected == 0 { return .none }
            return hotSelected == hot.count ? .all : .partial
        }
        if selectedFolderIds.contains(folderId) { return hotSelected == hot.count ? .all : .partial }
        return hotSelected > 0 ? .partial : .none
    }

    func hotPaths(inFolder folderId: String) -> Set<String> {
        hotPathsByFolderId[folderId] ?? []
    }

    /// True when every member of the folder row is hot, so its own checkbox is the only way to tick it.
    func isFullyHot(_ folderId: String) -> Bool {
        guard let hot = hotPathsByFolderId[folderId], let meta = metaByFolderId[folderId] else { return false }
        return hot.count >= meta.itemCount
    }

    private func bulkFolderIds(_ folderIds: Set<String>) -> Set<String> {
        folderIds.filter { !isFullyHot($0) }
    }

    private mutating func rebuildHotIndex() {
        var byFolder: [String: Set<String>] = [:]
        for path in hotPaths {
            if let fid = folderIdByPath[path] { byFolder[fid, default: []].insert(path) }
        }
        hotPathsByFolderId = byFolder
        selectedFolderIds = bulkFolderIds(selectedFolderIds)
    }

    /// Same coverage rules as `recomputeMetrics`: hot members count only when ticked themselves.
    private func permanentSelection() -> CleanupRouteTotals.Part {
        let viaFolders = selectedFolderIds.reduce(into: Set<String>()) { paths, id in
            paths.formUnion(permanentPathsByFolderId[id] ?? [])
        }.subtracting(hotPaths)
        let selected = viaFolders.union(selectedPaths.intersection(permanentPaths))
        return .init(count: selected.count, bytes: selected.reduce(0) { $0 + (pathMetaByPath[$1]?.bytes ?? 0) })
    }

    /// O(selected folders + individual, hot and permanent paths) — never scans all findings.
    private mutating func recomputeMetrics() {
        var count = 0
        var bytes: Int64 = 0
        var review = 0
        var reviewBytes: Int64 = 0
        for id in selectedFolderIds {
            guard let meta = metaByFolderId[id] else { continue }
            count += meta.itemCount
            bytes += meta.bytes
            review += meta.reviewCount
            reviewBytes += meta.reviewBytes
            // Hot members are never covered by their folder.
            for path in hotPathsByFolderId[id] ?? [] {
                guard let hot = pathMetaByPath[path] else { continue }
                count -= 1
                bytes -= hot.bytes
                guard hot.riskLevel == .review else { continue }
                review -= 1
                reviewBytes -= hot.bytes
            }
        }
        var hotCount = 0
        for path in selectedPaths {
            // Skip if already counted via its folder.
            if !hotPaths.contains(path), let fid = folderIdByPath[path], selectedFolderIds.contains(fid) { continue }
            guard let meta = pathMetaByPath[path], meta.riskLevel != .advanced else { continue }
            count += 1
            bytes += meta.bytes
            if meta.riskLevel == .review {
                review += 1
                reviewBytes += meta.bytes
            }
            if hotPaths.contains(path) { hotCount += 1 }
        }
        selectedCount = count
        selectedBytes = bytes
        selectedReviewCount = review
        selectedReviewBytes = reviewBytes
        selectedHotCount = hotCount
        selectedPermanent = permanentSelection()
    }
}
