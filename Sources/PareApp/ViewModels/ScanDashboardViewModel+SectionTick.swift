import Foundation
import PareCore

/// What the next click on the checkbox of a section or its fold does; worked out once per drawing.
struct SectionTick: Equatable {
    /// All that a click may tick, ticked already or not.
    let folderIds: Set<String>
    /// Everything it may tick is ticked, so the click clears instead.
    let clears: Bool
    /// False when a click would do nothing.
    let isOffered: Bool
    let takesReview: Bool
    /// Why some rows stay unticked after a click that ticks; nil when none does.
    let leftOutNote: String?

    var help: String {
        let action: String
        switch act {
        case .clear: action = "Untick all."
        case .takeReview: action = "Select all, Review included."
        case .takeAll: action = "Select all."
        case .takeSafe: action = "Select safe rows."
        }
        return leftOutNote.map { "\(action)\n\($0)" } ?? action
    }

    /// VoiceOver's name of the checkbox.
    func label(title: String) -> String {
        let action: String
        switch act {
        case .clear: action = "Untick all in \(title)"
        case .takeReview: action = "Select all in \(title), Review included"
        case .takeAll: action = "Select all in \(title)"
        case .takeSafe: action = "Select safe rows in \(title)"
        }
        return leftOutNote.map { "\(action). \($0)" } ?? action
    }

    private enum Act { case clear, takeReview, takeAll, takeSafe }

    private var act: Act {
        if clears { return .clear }
        if takesReview { return .takeReview }
        return leftOutNote == nil ? .takeAll : .takeSafe
    }

    static let ownTickNote = "Some rows need their own tick."
    static let waitingNote = "Review rows wait for the check for recent changes."
}

// MARK: - Section ticks (one click takes a section's rows, Review included)

extension ScanDashboardViewModel {
    func sectionTick(_ section: CleanSection, now: Date = Date()) -> SectionTick {
        tick(safeIds: section.safeFolderIds, allIds: section.folderIds, review: section.bulkReviewRows, now: now)
    }

    func smallRowsTick(_ section: CleanSection, now: Date = Date()) -> SectionTick {
        let review = section.bulkReviewRows.filter { section.smallFolderIds.contains($0.id) }
        return tick(safeIds: section.smallSafeFolderIds, allIds: section.smallFolderIds, review: review, now: now)
    }

    /// Ticks all the section may tick, or clears it once that is ticked. Built again from the list, so an outdated button
    /// cannot tick a row that is held by now.
    func toggleCleanSection(_ section: CleanSection, now: Date = Date()) {
        guard let current = cleanSections.first(where: { $0.group == section.group }) else { return }
        toggleGroup(sectionTick(current, now: now), allFolderIds: current.folderIds)
    }

    /// Fold-row tick: same rule, limited to the folded rows.
    func toggleSmallRows(_ section: CleanSection, now: Date = Date()) {
        guard let current = cleanSections.first(where: { $0.group == section.group }) else { return }
        toggleGroup(smallRowsTick(current, now: now), allFolderIds: current.smallFolderIds)
    }

    /// Held back from every bulk tick. Unknown counts as recent: a project without an idle label, a cache without a date.
    func isHeldBack(_ row: CleanRow, now: Date) -> Bool {
        if selection.isFullyHot(row.id) { return true }
        if row.owner.kind == .project || row.record.category == .projectArtifacts { return !isKnownIdle(row.owner, now: now) }
        return !datedFolderIds.contains(row.id)
    }

    // MARK: Private

    private func tick(safeIds: Set<String>, allIds: Set<String>, review: [CleanRow], now: Date) -> SectionTick {
        // Review rows wait for the labels: before them nobody knows which ones are held.
        let isWaiting = arePicksWaitingForLabels
        let free = isWaiting ? [] : review.filter { !isHeldBack($0, now: now) }
        let ids = safeIds.union(free.map(\.id))
        let clears = selection.clearsOnToggle(bulkFolderIds: ids)
        let leavesRowsOut = selection.leavesRowsOut(ticking: ids, of: allIds)
        let note = isWaiting && !review.isEmpty ? SectionTick.waitingNote : SectionTick.ownTickNote
        return SectionTick(
            folderIds: ids, clears: clears,
            isOffered: !clears || selection.selectionState(of: allIds) != .none,
            takesReview: !free.isEmpty,
            leftOutNote: leavesRowsOut ? note : nil
        )
    }

    private func isKnownIdle(_ owner: FolderOwner, now: Date) -> Bool {
        guard let label = owner.projectRoot.flatMap({ projectActivity[$0] }) else { return false }
        return !label.isActive(now: now)
    }
}
