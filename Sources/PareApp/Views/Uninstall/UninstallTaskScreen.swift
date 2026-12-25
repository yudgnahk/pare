import AppKit
import PareCore
import SwiftUI

/// Uninstall on the task frame: Review with choices and ticks, Progress, then what happened to each app.
struct UninstallTaskScreen: View {
    @ObservedObject var viewModel: AppManagerViewModel
    /// Observed so the waiting line comes and goes with the work it names.
    @ObservedObject var tasks: TaskCenter

    @Environment(\.pareDisplayScale) private var scale
    @State private var openKeys: Set<String> = []

    var body: some View {
        if let batch = viewModel.uninstallBatch, let phase = UninstallTaskText.phase(of: viewModel.uninstallState) {
            TaskScreen(phase: phase, header: header(batch), footer: footer(batch), onLeave: viewModel.leaveTask) {
                if batch.items.count > 1, phase == .review { allAppsChoice(batch) }
                appList(batch)
            }
            .onAppear {
                if batch.items.count == 1 { openKeys = Set(batch.items.map(\.id)) }
            }
            .onChange(of: phase) { next in
                // One app's Result starts opened; a row with nothing kept has nothing to open.
                if next == .result, batch.items.count == 1 { openKeys.formUnion(batch.items.map(\.id)) }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                viewModel.recheckBundles()
            }
        }
    }

    private var waitingFor: String? { viewModel.busyCheck() }

    // MARK: - Bars

    private func header(_ batch: UninstallBatch) -> TaskHeaderModel {
        let (state, outcomes) = (viewModel.uninstallState, viewModel.uninstallOutcomes)
        let title = UninstallTaskText.title(batch: batch, state: state, outcomes: outcomes)
        let facts = UninstallTaskText.facts(batch: batch, state: state, outcomes: outcomes)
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
            return TaskFooterModel()
        case .finished:
            guard viewModel.hasRefusedApps else { return TaskFooterModel() }
            return TaskFooterModel(secondary: [TaskAction(title: "Try Again", run: viewModel.retryRefusedApps)])
        }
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

    private func appList(_ batch: UninstallBatch) -> some View {
        let outcomes = Dictionary(uniqueKeysWithValues: viewModel.uninstallOutcomes.map { ($0.id, $0) })
        let isRunning = viewModel.uninstallState == .uninstalling
        let currentID = isRunning ? batch.items.first { outcomes[$0.id] == nil }?.id : nil
        return LazyVStack(spacing: 8) {
            ForEach(batch.items) { item in
                let outcome = outcomes[item.id]
                UninstallAppRow(
                    item: item,
                    icon: viewModel.uninstallIcon(for: item.app),
                    outcome: outcome,
                    isCurrent: item.id == currentID,
                    isEditable: isEditable,
                    canOpen: outcome.map { !$0.kept.isEmpty } ?? item.isChecked,
                    isOpen: openKeys.contains(item.id),
                    onToggle: { toggle(item.id) },
                    onChoice: { viewModel.setChoice($0, for: item) },
                    nextStep: nextStep(item, outcome: outcome)
                ) {
                    details(item, outcome: outcome)
                }
            }
        }
    }

    private var isEditable: Bool { viewModel.uninstallState == .confirming }

    private func toggle(_ key: String) { openKeys = openKeys.symmetricDifference([key]) }

    @ViewBuilder
    private func details(_ item: AppUninstallItem, outcome: AppUninstallOutcome?) -> some View {
        if let outcome {
            UninstallKeptList(
                groups: UninstallGroups.keptGroups(outcome.kept, leftovers: item.leftovers ?? []),
                isOpen: { openKeys.contains(UninstallOpenKey.kept($0.id, app: item.id)) },
                onToggleOpen: { toggle(UninstallOpenKey.kept($0.id, app: item.id)) }
            )
        } else {
            UninstallGroupList(item: item, isEditable: isEditable, actions: UninstallGroupActions(
                isOpen: { openKeys.contains(UninstallOpenKey.group($0.id, app: item.id)) },
                onToggleOpen: { toggle(UninstallOpenKey.group($0.id, app: item.id)) },
                onTickGroup: { viewModel.setGroup($0.kind, ticked: $1, for: item) },
                onTickPath: { viewModel.setLeftover($0, ticked: $1, for: item) }
            ))
        }
    }

    private func nextStep(_ item: AppUninstallItem, outcome: AppUninstallOutcome?) -> UninstallNextStep {
        UninstallNextStep(
            item: item, outcome: outcome,
            canQuit: viewModel.quittableAppIDs.contains(item.id),
            homebrew: viewModel.homebrewRecords[item.id],
            waitingFor: waitingFor,
            onQuit: { viewModel.quitAndContinue(item.app) },
            onRemoveRecord: { viewModel.removeHomebrewRecord(of: item.app) }
        )
    }
}

/// Names what is open in the task: an app's row, or one of its groups.
enum UninstallOpenKey {
    static func group(_ groupID: String, app appID: String) -> String { "\(appID)\u{1F}\(groupID)" }
    static func kept(_ groupID: String, app appID: String) -> String { "\(appID)\u{1F}kept\u{1F}\(groupID)" }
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
