import AppKit
import Combine
import Foundation
import PareCore

/// The uninstall task as the shell sees it, and the words of its header; pure, so each state can be tested.
enum UninstallTaskText {
    typealias State = AppManagerViewModel.UninstallState

    static let undoingTitle = "Undoing the uninstall"
    static let stopNote = "Stop finishes the app it is on."
    static let stoppingNote = "Stopping. Finishes the app it is on."

    static func status(
        batch: UninstallBatch?, state: State, outcomes: [AppUninstallOutcome], records: [UninstallRecord] = [],
        systemGuides: [String: SystemFilesGuide] = [:], homebrew: [String: HomebrewRecordStep] = [:]
    ) -> TaskStatus? {
        guard let batch, let phase = phase(of: state) else { return nil }
        var status = TaskStatus(
            destination: .apps, kind: .uninstall, phase: phase,
            label: title(batch: batch, state: state, outcomes: outcomes, records: records)
        )
        if state == .uninstalling { status.fraction = fraction(batch: batch, outcomes: outcomes) }
        if phase == .result {
            let back = appsPutBack(records)
            status.hasProblems = hasProblems(outcomes: outcomes, records: records)
            status.needsFollowUp = homebrew.contains { !back.contains($0.key) && $0.value != .removed }
                || hasSystemFilesLeft(batch, outcomes: outcomes, back: back, guides: systemGuides)
        }
        return status
    }

    /// System files are never ticked, so no outcome counts them; without a guide they are still being read.
    private static func hasSystemFilesLeft(
        _ batch: UninstallBatch, outcomes: [AppUninstallOutcome], back: Set<String>, guides: [String: SystemFilesGuide]
    ) -> Bool {
        batch.items.contains { item in
            let outcome = outcomes.first { $0.id == item.id }
            let mode = SystemFilesMode.of(item, outcome: outcome, state: .finished, isBack: back.contains(item.id))
            return mode == .result && guides[item.id].map(SystemFilesText.needsUser) ?? true
        }
    }

    /// An app that is back is no problem; an item an Undo could not put back is one, and so is an Undo that was not recorded.
    private static func hasProblems(outcomes: [AppUninstallOutcome], records: [UninstallRecord]) -> Bool {
        let back = appsPutBack(records)
        let undone = UninstallUndoSummary(records)
        return undone?.isComplete == false || undone?.recordSaveFailed == true || outcomes.contains { !$0.isClean && !back.contains($0.id) }
    }

    static func appsPutBack(_ records: [UninstallRecord]) -> Set<String> {
        Set(records.filter(\.isAppBack).map(\.appID))
    }

    static func phase(of state: State) -> TaskPhase? {
        switch state {
        case .idle: return nil
        case .confirming: return .review
        case .uninstalling, .undoing: return .progress
        case .finished: return .result
        }
    }

    static func title(
        batch: UninstallBatch, state: State, outcomes: [AppUninstallOutcome], records: [UninstallRecord] = []
    ) -> String {
        switch state {
        case .idle, .confirming: return batch.question
        case .uninstalling: return runningTitle(batch: batch, outcomes: outcomes)
        case .undoing: return undoingTitle
        case .finished:
            return UninstallUndoSummary(records)?.title ?? finishedTitle(batch: batch, outcomes: outcomes, records: records)
        }
    }

    static func facts(
        batch: UninstallBatch, state: State, outcomes: [AppUninstallOutcome], records: [UninstallRecord] = []
    ) -> String {
        switch state {
        case .finished:
            if let undone = UninstallUndoSummary(records) { return undone.facts }
            let line = UninstallSummary(outcomes).undoLine
            return outcomes.contains(where: \.wasStopped) ? "Stopped · \(line)" : line
        case .uninstalling: return "Moving to Trash…"
        case .undoing: return "Putting items back from the Trash…"
        case .idle, .confirming:
            guard batch.isChecked else { return "Checking leftovers…" }
            return "\(ScanReportPresenter.formatExactBytes(batch.totalBytes)) to Trash · Undo in History"
        }
    }

    /// The app being worked on; the last one stays current until the run ends.
    private static func currentIndex(batch: UninstallBatch, outcomes: [AppUninstallOutcome]) -> Int {
        max(0, min(outcomes.count, batch.items.count - 1))
    }

    private static func runningTitle(batch: UninstallBatch, outcomes: [AppUninstallOutcome]) -> String {
        let verb = batch.cleansOnlyLeftovers ? "Cleaning leftovers" : "Uninstalling"
        guard batch.items.count > 1 else {
            let name = batch.items.first?.app.name ?? "the app"
            return batch.cleansOnlyLeftovers ? "\(verb) of \(name)" : "\(verb) \(name)"
        }
        return "\(verb) \(currentIndex(batch: batch, outcomes: outcomes) + 1) of \(batch.items.count)"
    }

    private static func finishedTitle(
        batch: UninstallBatch, outcomes: [AppUninstallOutcome], records: [UninstallRecord]
    ) -> String {
        let back = appsPutBack(records)
        let removed = outcomes.filter { $0.isAppRemoved && !back.contains($0.id) }.count
        if batch.items.count > 1 { return "\(removed) of \(batch.items.count) uninstalled" }
        let name = batch.items.first?.app.name ?? "The app"
        return removed == 1 ? "\(name) uninstalled" : "\(name) not uninstalled"
    }

    private static func fraction(batch: UninstallBatch, outcomes: [AppUninstallOutcome]) -> Double? {
        guard batch.items.count > 1 else { return nil }
        return Double(currentIndex(batch: batch, outcomes: outcomes)) / Double(batch.items.count)
    }
}

extension AppManagerViewModel: TaskFlow {
    /// Built from the sent values: `@Published` sends before the property changes.
    var taskStatus: AnyPublisher<TaskStatus?, Never> {
        $uninstallBatch.combineLatest($uninstallState, $uninstallOutcomes, $uninstallRecords)
            .combineLatest($systemGuides, $homebrewRecords)
            .map { task, guides, homebrew in
                UninstallTaskText.status(
                    batch: task.0, state: task.1, outcomes: task.2, records: task.3, systemGuides: guides, homebrew: homebrew
                )
            }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    func leaveTask() { closeUninstall() }

    /// Reads every bundle and its leftovers again; ticks made by hand stay.
    func refreshReview() {
        guard uninstallState == .confirming, let batch = uninstallBatch else { return }
        let fresh = batch.retrying(Set(batch.items.map(\.id))).updatingBundleStates(bundleState)
        uninstallBatch = fresh
        checkLeftovers(of: fresh)
    }

    func uninstallIcon(for app: InstalledApp) -> NSImage {
        if let known = uninstallIcons[app.id] { return known }
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        uninstallIcons[app.id] = icon
        return icon
    }
}
