import Foundation
import PareCore

/// How far a pick click moved the selection; negative when it removed.
struct ReviewPickChange: Equatable {
    let count: Int
    let bytes: Int64
}

// MARK: - Review picks (Projects only: one click adds a named set of dependency folders)

extension ScanDashboardViewModel {
    /// No pick before the labels land or during a rescan: a row could join before it can be held.
    var arePicksWaitingForLabels: Bool {
        isLabelingCacheActivity || state != .success
    }

    /// The picks of the Projects section as listed; empty for every other section and while labels are pending.
    func reviewPicks(for section: CleanSection, now: Date = Date()) -> [ReviewPick] {
        arePicksWaitingForLabels ? [] : pickPass(over: section, now: now).picks
    }

    /// What a click on the pick adds; a pick with nothing left to add is ticked, and a click removes its set.
    func pickAddition(_ pick: ReviewPick) -> (count: Int, bytes: Int64) {
        selection.addable(pick.folderIds)
    }

    func isPickTicked(_ pick: ReviewPick) -> Bool {
        pickAddition(pick).count == 0
    }

    /// Adds the pick's rows, or removes them all when none is left to add; nil when the pick is no longer offered.
    @discardableResult
    func togglePick(_ pick: ReviewPick, now: Date = Date()) -> ReviewPickChange? {
        // Built again from the list, so an outdated button cannot tick a row that is held by now.
        guard let section = cleanSections.first(where: { $0.group == .projects }),
              let current = reviewPicks(for: section, now: now).first(where: { $0.id == pick.id }) else { return nil }
        let count = selection.selectedCount
        let bytes = selection.selectedBytes
        setPickFolders(current.folderIds, ticked: !isPickTicked(current))
        return ReviewPickChange(count: selection.selectedCount - count, bytes: selection.selectedBytes - bytes)
    }

    /// Says how many dependency folders no pick takes; nil when none is held or no pick is shown beside it.
    func leftOutText(for section: CleanSection, now: Date = Date()) -> String? {
        arePicksWaitingForLabels ? nil : Self.leftOutText(pickPass(over: section, now: now))
    }

    static func allLeftOutText(count: Int) -> String {
        count == 1
            ? "1 dependency folder is recent or unchecked. Tick it by hand."
            : "All \(count) dependency folders are recent or unchecked. Tick them one by one."
    }

    // MARK: One pass over the rows

    /// Everything one drawing of the picks needs, so that no chip walks the rows again.
    struct PickPass {
        var picks: [ReviewPick] = []
        var candidateCount = 0
        var heldCount = 0
        /// Rows whose size is a lower bound.
        var partialIds: Set<String> = []
    }

    func pickPass(over section: CleanSection, now: Date) -> PickPass {
        let rows = pickCandidates(in: section)
        guard !rows.isEmpty else { return PickPass() }
        let held = heldPickIds(rows, now: now)
        return PickPass(
            picks: ReviewPicks.make(rows: rows, idleDays: idleDays(for: rows, now: now), heldFolderIds: held),
            candidateCount: rows.count, heldCount: held.count,
            partialIds: Set(rows.filter(\.record.hasPartialSize).map(\.id))
        )
    }

    static func leftOutText(_ pass: PickPass) -> String? {
        guard pass.heldCount > 0 else { return nil }
        if pass.heldCount == pass.candidateCount { return allLeftOutText(count: pass.heldCount) }
        return pass.picks.isEmpty ? nil : "\(pass.heldCount) left out: edited recently or not checked"
    }

    /// Whether the section lists a row that a pick could take, held or not.
    func hasPickCandidates(in section: CleanSection) -> Bool { !pickCandidates(in: section).isEmpty }

    // MARK: Private

    /// Review dependency folders of the listed Projects section, capped and folded rows included.
    private func pickCandidates(in section: CleanSection) -> [CleanRow] {
        guard section.group == .projects else { return [] }
        return cleanRows.filter {
            $0.group == .projects && section.folderIds.contains($0.id) && ReviewPicks.kind(of: $0) != nil
        }
    }

    /// Fully held rows, and rows whose project has no idle label: unknown counts as active.
    private func heldPickIds(_ rows: [CleanRow], now: Date) -> Set<String> {
        Set(rows.filter { selection.isFullyHot($0.id) || !isKnownIdle($0.owner, now: now) }.map(\.id))
    }

    private func isKnownIdle(_ owner: FolderOwner, now: Date) -> Bool {
        guard let label = owner.projectRoot.flatMap({ projectActivity[$0] }) else { return false }
        return !label.isActive(now: now)
    }

    private func idleDays(for rows: [CleanRow], now: Date) -> [String: Int] {
        var days: [String: Int] = [:]
        for row in rows {
            guard let root = row.owner.projectRoot, days[root] == nil,
                  let edited = projectActivity[root]?.newestEditDate else { continue }
            days[root] = ReviewPicks.idleDays(since: edited, now: now)
        }
        return days
    }
}
