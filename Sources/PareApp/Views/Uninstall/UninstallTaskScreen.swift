import AppKit
import PareCore
import SwiftUI

/// Uninstall on the task frame: Review with choices and ticks, Progress, then what happened to each app.
struct UninstallTaskScreen: View {
    @ObservedObject var viewModel: AppManagerViewModel
    /// Observed so the waiting line comes and goes with the work it names.
    @ObservedObject var tasks: TaskCenter

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        if let batch = viewModel.uninstallBatch, let phase = UninstallTaskText.phase(of: viewModel.uninstallState) {
            TaskScreen(phase: phase, header: header(batch), footer: footer(batch), onLeave: viewModel.leaveTask) {
                if batch.items.count > 1, phase == .review { allAppsChoice(batch) }
                if phase == .progress { progressBar(batch) }
                appList(batch)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                viewModel.recheckBundles()
                viewModel.recheckSystemFiles()
            }
        }
    }

    private var waitingFor: String? { viewModel.busyCheck() }

    // MARK: - Bars

    private func header(_ batch: UninstallBatch) -> TaskHeaderModel {
        let (state, outcomes, records) = (viewModel.uninstallState, viewModel.uninstallOutcomes, viewModel.uninstallRecords)
        let title = UninstallTaskText.title(batch: batch, state: state, outcomes: outcomes, records: records)
        let facts = UninstallTaskText.facts(batch: batch, state: state, outcomes: outcomes, records: records)
        return TaskHeaderModel(
            backTitle: AppDestination.apps.title, title: title, facts: facts, announcement: "\(title) \(facts)"
        )
    }

    private func footer(_ batch: UninstallBatch) -> TaskFooterModel {
        switch viewModel.uninstallState {
        case .idle, .confirming:
            // Destructive, so the frame gives it no Return: moving files is always a deliberate click.
            return TaskFooterModel(note: waitingFor.map(TaskBusyText.waiting(for:)), primary: TaskAction(
                title: batch.cleansOnlyLeftovers ? "Clean Leftovers" : "Uninstall", symbol: "trash", isDestructive: true,
                isEnabled: viewModel.canConfirmUninstall && waitingFor == nil, run: viewModel.confirmUninstall
            ))
        case .uninstalling:
            return viewModel.offersStop ? stopFooter : TaskFooterModel()
        case .undoing:
            return TaskFooterModel()
        case .finished:
            return resultFooter
        }
    }

    /// One app is never cut short; with one app the frame says it finishes by itself.
    private var stopFooter: TaskFooterModel {
        let note = viewModel.isStoppingUninstall
            ? UninstallTaskText.stoppingNote : (viewModel.canStopUninstall ? UninstallTaskText.stopNote : "Finishes by itself.")
        return TaskFooterModel(note: note, secondary: [
            TaskAction(title: "Stop", isEnabled: viewModel.canStopUninstall, run: viewModel.stopUninstall),
        ])
    }

    private var resultFooter: TaskFooterModel {
        let blocker = viewModel.canUndoUninstall ? viewModel.undoBlocker : nil
        let undo = TaskAction(
            title: "Undo", symbol: "arrow.uturn.backward", isEnabled: blocker == nil, run: viewModel.undoUninstall
        )
        let again = TaskAction(title: "Try Again", run: viewModel.retryRefusedApps)
        return TaskFooterModel(
            note: blocker,
            secondary: (viewModel.canUndoUninstall ? [undo] : []) + (viewModel.hasRefusedApps ? [again] : [])
        )
    }

    // MARK: - Content

    private func allAppsChoice(_ batch: UninstallBatch) -> some View {
        HStack(spacing: 8) {
            Spacer(minLength: 8)
            Text("All apps")
                .font(scale.caption)
                .foregroundStyle(AppTheme.textSecondary)
            UninstallChoiceMenu(title: batch.choiceTitle, label: "Data for all apps") { viewModel.applyToAll($0) }
        }
    }

    /// Apps finished in this run, or records put back in this Undo.
    private func progressBar(_ batch: UninstallBatch) -> some View {
        let isUndo = viewModel.uninstallState == .undoing
        let total = viewModel.uninstallRunCount
        let done = isUndo ? total - viewModel.undoQueue.count : viewModel.uninstallOutcomes.count
        return UninstallProgressBar(
            done: done, total: viewModel.offersStop || isUndo ? total : 1,
            label: UninstallTaskText.title(batch: batch, state: viewModel.uninstallState, outcomes: viewModel.uninstallOutcomes)
        )
    }

    private func appList(_ batch: UninstallBatch) -> some View {
        let outcomes = Dictionary(uniqueKeysWithValues: viewModel.uninstallOutcomes.map { ($0.id, $0) })
        let inputs = UninstallRowState.Inputs(
            state: viewModel.uninstallState, outcomes: viewModel.uninstallOutcomes,
            records: viewModel.uninstallRecords, undoQueue: viewModel.undoQueue
        )
        return LazyVStack(spacing: 8) {
            ForEach(batch.items) { item in
                let outcome = outcomes[item.id]
                let systemMode = viewModel.systemFilesMode(of: item, outcome: outcome)
                let kept = shownKept(item, outcome, systemMode)
                UninstallAppRow(
                    item: item,
                    icon: viewModel.uninstallIcon(for: item.app),
                    outcome: outcome,
                    state: UninstallRowState.of(item, in: batch, inputs),
                    isEditable: isEditable,
                    canOpen: outcome.map { _ in !kept.isEmpty } ?? item.hasFilesToShow,
                    isOpen: viewModel.isOpen(UninstallOpenKey.app(item.id)),
                    onToggle: { viewModel.toggleOpen(UninstallOpenKey.app(item.id)) },
                    onChoice: { viewModel.setChoice($0, for: item) },
                    nextStep: nextStep(item, outcome: outcome),
                    systemFiles: systemFiles(item, mode: systemMode)
                ) {
                    details(item, kept: outcome.map { _ in kept })
                }
            }
        }
    }

    private var isEditable: Bool { viewModel.uninstallState == .confirming }

    @ViewBuilder
    private func details(_ item: AppUninstallItem, kept: [AppUninstallSkip]?) -> some View {
        if let kept {
            UninstallKeptList(
                groups: UninstallGroups.keptGroups(kept, leftovers: item.leftovers ?? []),
                categories: Dictionary(
                    (item.leftovers ?? []).map { ($0.path, $0.category.rawValue) }, uniquingKeysWith: { first, _ in first }
                ),
                isOpen: { viewModel.isOpen(UninstallOpenKey.kept($0.id, app: item.id)) },
                onToggleOpen: { viewModel.toggleOpen(UninstallOpenKey.kept($0.id, app: item.id)) }
            )
        } else {
            UninstallGroupList(item: item, isEditable: isEditable, actions: UninstallGroupActions(
                isOpen: { viewModel.isOpen(UninstallOpenKey.group($0.id, app: item.id)) },
                onToggleOpen: { viewModel.toggleOpen(UninstallOpenKey.group($0.id, app: item.id)) },
                onTickGroup: { viewModel.setGroup($0.kind, ticked: $1, for: item) },
                onTickPath: { viewModel.setLeftover($0, ticked: $1, for: item) },
                pathLimit: { viewModel.uninstallPathLists.limit(of: UninstallOpenKey.group($0.id, app: item.id)) },
                onShowMore: { viewModel.showMorePaths(of: UninstallOpenKey.group($0.id, app: item.id)) }
            ))
        }
    }

    /// The open guide lists the system files with their reasons, so the kept list does not repeat them.
    private func shownKept(_ item: AppUninstallItem, _ outcome: AppUninstallOutcome?, _ mode: SystemFilesMode) -> [AppUninstallSkip] {
        guard let outcome else { return [] }
        guard mode == .result, viewModel.systemGuides[item.id] != nil else { return outcome.kept }
        let guided = Set((item.leftovers ?? []).filter { UninstallGroups.kind(of: $0) == .systemFiles }.map(\.path))
        return outcome.kept.filter { !guided.contains($0.path) }
    }

    private func systemFiles(_ item: AppUninstallItem, mode: SystemFilesMode) -> SystemFilesSection {
        SystemFilesSection(
            appName: item.app.name, mode: mode, guide: viewModel.systemGuides[item.id],
            actions: SystemFilesActions(
                onOpenUninstaller: { viewModel.openUninstaller(of: item) },
                onShowInFinder: { viewModel.showSystemFilesInFinder(of: item) },
                onShowFile: { viewModel.showSystemFile($0, of: item) },
                onOpenLoginItems: viewModel.openLoginItemsSettings
            )
        )
    }

    private func nextStep(_ item: AppUninstallItem, outcome: AppUninstallOutcome?) -> UninstallNextStep {
        UninstallNextStep(
            item: item, outcome: outcome,
            canQuit: viewModel.quittableAppIDs.contains(item.id),
            homebrew: viewModel.homebrewRecords[item.id],
            waitingFor: waitingFor ?? (viewModel.uninstallState == .undoing ? UninstallTaskText.undoingTitle : nil),
            onQuit: { viewModel.quitAndContinue(item.app) },
            onRemoveRecord: { viewModel.removeHomebrewRecord(of: item.app) }
        )
    }
}

#if DEBUG
struct UninstallTaskScreen_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            UninstallTaskScreen(viewModel: model(outcomes: []), tasks: TaskCenter())
                .previewDisplayName("Review")
            UninstallTaskScreen(viewModel: model(outcomes: SnapshotFixtures.uninstallOutcomes), tasks: TaskCenter())
                .previewDisplayName("Refused")
        }
    }

    @MainActor
    private static func model(outcomes: [AppUninstallOutcome]) -> AppManagerViewModel {
        let viewModel = AppManagerViewModel()
        viewModel.applySnapshotUninstall(
            apps: SnapshotFixtures.uninstallApps, selected: SnapshotFixtures.uninstallSelection,
            batch: SnapshotFixtures.uninstallBatch, outcomes: outcomes
        )
        return viewModel
    }
}
#endif
