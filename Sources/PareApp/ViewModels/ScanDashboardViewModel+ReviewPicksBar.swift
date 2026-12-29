import Foundation
import PareCore

/// What the picks' bar draws: chips and the held count, or one line in their place.
struct ReviewPicksBarContent: Equatable {
    var chips: [ReviewPickChip] = []
    /// The left-out line, or why there are no chips.
    var note: String?
}

/// One pick as its chip shows it.
struct ReviewPickChip: Identifiable, Equatable {
    let pick: ReviewPick
    let isTicked: Bool
    /// What a click adds, or takes away when ticked.
    let count: Int
    /// Nil when ticked: the size is counted in the action bar by then.
    let size: String?

    var id: String { pick.id }

    /// `+36 · 5 GB` before the click, `36` after it.
    var detail: String { size.map { "+\(count) · \($0)" } ?? "\(count)" }

    var help: String {
        if pick.id == ReviewPicks.allId { return "All dependencies" }
        return idleDays.map { "Projects with no edit in \($0) days or more" } ?? "\(pick.title) folders"
    }

    /// `Add 36 node_modules folders, 5 GB, to the selection`; ticked: `Remove 36 node_modules folders from the selection`.
    var accessibilityLabel: String {
        size.map { "Add \(spokenFolders), \($0), to the selection" } ?? "Remove \(spokenFolders) from the selection"
    }

    private var spokenFolders: String {
        let folders = count == 1 ? "folder" : "folders"
        if pick.id == ReviewPicks.allId { return "all dependencies, \(count) \(folders)" }
        return idleDays.map { "\(count) \(folders) idle for \($0) days or more" } ?? "\(count) \(pick.title) \(folders)"
    }

    private var idleDays: Int? { ReviewPicks.idleDayLimits.first { ReviewPicks.idleId(days: $0) == pick.id } }
}

// MARK: - Review picks on screen

extension ScanDashboardViewModel {
    static let picksLabel = "Add dependencies"
    static let picksPendingText = "Checking recent activity…"

    /// Nil when the section has nothing to pick, and during a rescan, whose rows are about to go.
    func reviewPicksBar(for section: CleanSection, now: Date = Date()) -> ReviewPicksBarContent? {
        guard section.group == .projects, state == .success else { return nil }
        if isLabelingCacheActivity {
            return hasPickCandidates(in: section) ? ReviewPicksBarContent(note: Self.picksPendingText) : nil
        }
        let pass = pickPass(over: section, now: now)
        let note = Self.leftOutText(pass)
        guard !pass.picks.isEmpty || note != nil else { return nil }
        return ReviewPicksBarContent(chips: pass.picks.map { chip($0, partialIds: pass.partialIds) }, note: note)
    }

    private func chip(_ pick: ReviewPick, partialIds: Set<String>) -> ReviewPickChip {
        let addition = pickAddition(pick)
        guard addition.count > 0 else {
            let count = selection.pickTotal(pick.folderIds).count
            return ReviewPickChip(pick: pick, isTicked: true, count: count, size: nil)
        }
        let unsized = pick.folderIds.intersection(partialIds).subtracting(selection.selectedFolderIds)
        return ReviewPickChip(
            pick: pick, isTicked: false, count: addition.count,
            size: ScanReportPresenter.formatFindingSize(bytes: addition.bytes, isComplete: unsized.isEmpty)
        )
    }

    /// Toggles the pick; returns what VoiceOver says, or nil when nothing changed.
    func clickPick(_ pick: ReviewPick, now: Date = Date()) -> String? {
        guard let change = togglePick(pick, now: now), change.count != 0 else { return nil }
        return Self.pickAnnouncement(change, selectedCount: selectedCandidatesCount, selectedBytes: selectedCandidatesBytes)
    }

    /// `36 added. 184 selected, 6.6 GB.`
    static func pickAnnouncement(_ change: ReviewPickChange, selectedCount: Int, selectedBytes: Int64) -> String {
        let moved = "\(abs(change.count)) \(change.count > 0 ? "added" : "removed")."
        guard selectedCount > 0 else { return "\(moved) Nothing selected." }
        return "\(moved) \(selectedCount) selected, \(ScanReportPresenter.formatBytes(selectedBytes))."
    }
}
