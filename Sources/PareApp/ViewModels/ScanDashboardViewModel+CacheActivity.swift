import Foundation
import PareCore

// MARK: - Hot cache rows (confirmation copy)

extension ScanDashboardViewModel {
    /// Ticked recent rows; possible only copies and rows with an unknown last write use the same hold.
    var selectedHotCount: Int {
        let unknown = cacheActivity.filter { $0.value.activity == .hot && $0.value.newestEntryDate == nil }.keys
        return selection.selectedHotCount - heldOnlyCopyPaths.union(unknown).filter(selection.isSelected(path:)).count
    }

    /// Shown when the user ticked rows that were written to recently.
    var hotSelectionNotice: String? { Self.hotNotice(count: selectedHotCount) }

    static func hotNotice(count: Int) -> String? {
        guard count > 0 else { return nil }
        let days = CacheActivityClassifier.defaultHotDays
        return "\(count) item\(count == 1 ? "" : "s") written to in the last \(days) days; "
            + "apps will rebuild \(count == 1 ? "it" : "them")."
    }

    // MARK: Row labels and held members

    /// Last-write label for a row that is not held; held rows show their reason instead.
    func activityText(forFolderId folderId: String) -> String? {
        guard holdReason(forFolderId: folderId) == nil else { return nil }
        return activityByFolderId[folderId]?.text(now: Date())
    }

    /// Hot members of a partly hot row; a fully hot row is ticked by its own checkbox instead.
    func heldMemberCount(forFolderId folderId: String) -> Int {
        guard !selection.isFullyHot(folderId) else { return 0 }
        return selection.hotPaths(inFolder: folderId).filter(selection.isSelectable(path:)).count
    }

    func areHeldMembersSelected(forFolderId folderId: String) -> Bool {
        let hot = selection.hotPaths(inFolder: folderId)
        return !hot.isEmpty && hot.allSatisfy(selection.isSelected(path:))
    }

    static func heldMembersMenuTitle(count: Int, selected: Bool) -> String {
        let noun = count == 1 ? "1 recent item" : "\(count) recent items"
        return selected ? "Leave Out \(noun)" : "Include \(noun)"
    }

    func cacheActivityText(path: String) -> String? {
        cacheActivity[path]?.text(now: Date())
    }

    /// The most recent write wins; an unknown date only when nothing in the folder has one.
    nonisolated static func newestLabel(_ labels: [CacheActivityLabel]) -> CacheActivityLabel? {
        labels.max { lhs, rhs in
            (lhs.newestEntryDate ?? .distantPast) < (rhs.newestEntryDate ?? .distantPast)
        }
    }
}
