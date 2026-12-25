import Foundation
import PareCore

// MARK: - Active projects (labels, reasons, confirmation copy)

extension ScanDashboardViewModel {
    /// Project roots in section order (largest first), so the budget goes to the biggest ones.
    func projectRootsForActivity() -> [String] {
        ownerSections.flatMap(\.groups).compactMap { $0.owner.kind == .project ? $0.owner.projectRoot : nil }
    }

    static let onlyCopyReason = "May be your only copy"

    static let uncheckedEditsReason = "Couldn't check for recent edits"

    /// `2 items: couldn't check for recent edits.`
    static func uncheckedNotice(count: Int) -> String? {
        let reason = uncheckedEditsReason.prefix(1).lowercased() + uncheckedEditsReason.dropFirst()
        return count > 0 ? "\(count) item\(count == 1 ? "" : "s"): \(reason)." : nil
    }

    static let writtenRecentlyReason = "Written to recently"

    static var recentlyEditedReason: String {
        "Edited in the last \(CacheActivityClassifier.defaultHotDays) days"
    }

    /// Why a row starts unticked; nil for rows that are not held.
    func holdReason(forFolderId folderId: String) -> String? {
        let hot = selection.hotPaths(inFolder: folderId)
        guard let sample = hot.sorted().first else { return nil }
        if !hot.isDisjoint(with: heldOnlyCopyPaths) { return Self.onlyCopyReason }
        let projectHeld = hot.intersection(heldProjectPaths)
        if !projectHeld.isEmpty {
            return projectHeld.isSubset(of: uncheckedProjectPaths) ? Self.uncheckedEditsReason : Self.recentlyEditedReason
        }
        return cacheActivityText(path: sample) ?? Self.writtenRecentlyReason
    }

    /// Help for a group checkbox whose safe rows are all held; nil otherwise.
    func groupHoldReason(safeFolderIds: Set<String>) -> String? {
        guard !safeFolderIds.isEmpty, safeFolderIds.allSatisfy(selection.isFullyHot) else { return nil }
        let reasons = safeFolderIds.sorted().compactMap(holdReason(forFolderId:))
        guard let reason = reasons.first(where: { $0 == Self.recentlyEditedReason }) ?? reasons.first else { return nil }
        return "Held back: \(reason)"
    }
}
