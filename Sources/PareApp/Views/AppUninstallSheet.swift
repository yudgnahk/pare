import SwiftUI
import AppKit
import PareCore

/// Confirms one or more uninstalls, then shows what happened to each app.
struct AppUninstallSheet: View {
    @ObservedObject var viewModel: AppManagerViewModel

    @Environment(\.pareDisplayScale) private var scale
    @State private var expandedIDs: Set<String> = []

    var body: some View {
        ZStack {
            AppBackgroundView()
            if let batch = viewModel.uninstallBatch {
                VStack(spacing: 0) {
                    header(batch)
                        .padding(20)
                    Divider()
                    appList(batch)
                    Divider()
                    footer
                        .padding(20)
                }
                .onAppear {
                    if batch.items.count == 1 { expandedIDs = Set(batch.items.map(\.id)) }
                }
            }
        }
        .frame(minWidth: AppTheme.Sheet.standardWidth, idealWidth: AppTheme.Sheet.operationWidth, maxWidth: AppTheme.Sheet.operationWidth)
        .frame(minHeight: 340, idealHeight: AppTheme.Sheet.operationHeight, maxHeight: 620)
        // Closing now would hide why items stayed.
        .interactiveDismissDisabled(viewModel.uninstallState == .uninstalling)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            viewModel.recheckBundles()
        }
    }

    // MARK: - Header

    private func header(_ batch: UninstallBatch) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title(batch))
                    .font(scale.sheetTitle)
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(2)
                Text(subtitle(batch))
                    .font(scale.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            Spacer(minLength: 8)
            if batch.items.count > 1, viewModel.uninstallState == .confirming {
                Text("All apps")
                    .font(scale.caption)
                    .foregroundStyle(AppTheme.textSecondary)
                UninstallChoiceMenu(title: batch.choiceTitle, label: "Data for all apps") { viewModel.applyToAll($0) }
            }
        }
    }

    private var removedCount: Int { viewModel.uninstallOutcomes.filter(\.isAppRemoved).count }

    private func title(_ batch: UninstallBatch) -> String {
        if viewModel.uninstallState == .finished {
            let removed = removedCount
            if batch.items.count > 1 { return "\(removed) of \(batch.items.count) uninstalled" }
            return removed == 1 ? "\(batch.items[0].app.name) uninstalled" : "\(batch.items[0].app.name) not uninstalled"
        }
        if batch.items.count == 1, batch.items[0].bundleState == .gone { return "Clean leftovers of \(batch.items[0].app.name)?" }
        return batch.items.count == 1 ? "Uninstall \(batch.items[0].app.name)?" : "Uninstall \(batch.items.count) apps?"
    }

    private func subtitle(_ batch: UninstallBatch) -> String {
        switch viewModel.uninstallState {
        case .finished: return UninstallSummary(viewModel.uninstallOutcomes).undoLine
        case .uninstalling: return "Moving to Trash…"
        case .idle, .confirming:
            guard batch.isChecked else { return "Checking leftovers…" }
            return "\(ByteCountFormatter.string(fromByteCount: batch.totalBytes, countStyle: .file)) to Trash · Undo in History"
        }
    }

    // MARK: - Apps

    private func appList(_ batch: UninstallBatch) -> some View {
        let outcomes = Dictionary(uniqueKeysWithValues: viewModel.uninstallOutcomes.map { ($0.id, $0) })
        let isRunning = viewModel.uninstallState == .uninstalling
        let currentID = isRunning ? batch.items.first { outcomes[$0.id] == nil }?.id : nil
        return ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(batch.items) { item in
                    UninstallAppCard(
                        item: item,
                        outcome: outcomes[item.id],
                        isCurrent: item.id == currentID,
                        isEditable: viewModel.uninstallState == .confirming,
                        isExpanded: expandedIDs.contains(item.id),
                        onToggleExpand: { expandedIDs = expandedIDs.symmetricDifference([item.id]) },
                        onChoice: { viewModel.setChoice($0, for: item) },
                        onTick: { viewModel.setLeftover($0, ticked: $1, for: item) },
                        nextStep: UninstallNextStep(
                            item: item, outcome: outcomes[item.id],
                            canQuit: viewModel.quittableAppIDs.contains(item.id),
                            homebrew: viewModel.homebrewRecords[item.id],
                            onQuit: { viewModel.quitAndContinue(item.app) },
                            onRemoveRecord: { viewModel.removeHomebrewRecord(of: item.app) }
                        )
                    )
                }
            }
            .padding(20)
        }
    }

    private var cleansOnlyLeftovers: Bool {
        viewModel.uninstallBatch?.items.filter(\.canProceed).allSatisfy { $0.bundleState == .gone } == true
            && viewModel.uninstallBatch?.canUninstall == true
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 12) {
            Spacer()
            if viewModel.uninstallState == .finished {
                if viewModel.hasRefusedApps {
                    SecondaryActionButton(title: "Try Again") { viewModel.retryRefusedApps() }
                }
                SecondaryActionButton(title: "Done", role: .accent) { viewModel.closeUninstallSheet() }
                    .keyboardShortcut(.cancelAction)
            } else {
                SecondaryActionButton(title: "Cancel", isEnabled: viewModel.uninstallState != .uninstalling) {
                    viewModel.closeUninstallSheet()
                }
                .keyboardShortcut(.cancelAction)
                // No default-key shortcut: moving files must always be a deliberate click.
                PrimaryActionButton(
                    title: cleansOnlyLeftovers ? "Clean Leftovers" : "Uninstall",
                    systemImage: "trash",
                    isLoading: viewModel.uninstallState == .uninstalling,
                    style: .compact,
                    tint: .review,
                    isEnabled: viewModel.canConfirmUninstall
                ) { viewModel.confirmUninstall() }
            }
        }
    }
}

// MARK: - Choice menu

private struct UninstallChoiceMenu: View {
    let title: String
    let label: String
    let onSelect: (UninstallChoice) -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        Menu {
            ForEach(UninstallChoice.allCases, id: \.self) { choice in
                Button { onSelect(choice) } label: {
                    if choice.rawValue == title {
                        Label(choice.rawValue, systemImage: "checkmark")
                    } else {
                        Text(choice.rawValue)
                    }
                }
            }
        } label: {
            Text(title)
                .font(scale.caption)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Keep data removes only the app, caches, logs and saved window state")
        .accessibilityLabel(label)
        .accessibilityValue(title)
    }
}

// MARK: - App card

private struct UninstallAppCard: View {
    let item: AppUninstallItem
    let outcome: AppUninstallOutcome?
    let isCurrent: Bool
    let isEditable: Bool
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    let onChoice: (UninstallChoice) -> Void
    let onTick: (AppLeftover, Bool) -> Void
    let nextStep: UninstallNextStep

    @Environment(\.pareDisplayScale) private var scale
    /// Kept from first appearance: a trashed bundle only yields the generic icon.
    @State private var icon: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                expandButton
                Image(nsImage: icon ?? NSWorkspace.shared.icon(forFile: item.app.path))
                    .resizable()
                    .frame(width: scale.scaled(32), height: scale.scaled(32))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.app.name)
                        .font(scale.rowTitle)
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                    Text(detail)
                        .font(scale.rowMeta)
                        .foregroundStyle(detailColor)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(item.app.path)
                }
                Spacer(minLength: 8)
                trailing
            }
            nextStep
            if isExpanded { details }
        }
        .padding(AppTheme.Spacing.md)
        .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous))
        .onAppear { icon = icon ?? NSWorkspace.shared.icon(forFile: item.app.path) }
    }

    private var detail: String { outcome?.message ?? item.stateText ?? item.app.path }

    private var detailColor: Color {
        if let outcome { return outcome.isClean ? AppTheme.success : AppTheme.warning }
        return item.stateText == nil ? AppTheme.textSecondary : AppTheme.warning
    }

    private var expandButton: some View {
        Button(action: onToggleExpand) {
            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                .font(scale.font(11, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(isExpanded ? "Hide leftovers of \(item.app.name)" : "Show leftovers of \(item.app.name)")
    }

    @ViewBuilder
    private var trailing: some View {
        if let outcome {
            Image(systemName: outcome.isClean ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(outcome.isClean ? AppTheme.success : AppTheme.warning)
                .accessibilityHidden(true)
        } else if isCurrent || !item.isChecked {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(isCurrent ? "Uninstalling" : "Checking leftovers")
        } else if item.canProceed {
            Text(ByteCountFormatter.string(fromByteCount: item.totalBytes, countStyle: .file))
                .font(scale.font(12, weight: .semibold, design: .rounded))
                .foregroundStyle(AppTheme.textPrimary)
        }
        if isEditable {
            UninstallChoiceMenu(title: item.choiceTitle, label: "Data of \(item.app.name)", onSelect: onChoice)
        }
    }

    @ViewBuilder
    private var details: some View {
        if let outcome {
            ForEach(outcome.kept, id: \.path) { skip in
                UninstallPathLine(title: "Kept", path: skip.path, note: skip.reason, showsFinder: true)
            }
        } else if let leftovers = item.leftovers {
            if leftovers.isEmpty {
                Text("No leftovers found")
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            ForEach(leftovers) { leftover in
                HStack(spacing: 8) {
                    Toggle("", isOn: Binding(get: { item.isTicked(leftover) }, set: { onTick(leftover, $0) }))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .disabled(!isEditable || leftover.isReportOnly)
                        .accessibilityLabel("\(leftover.category.rawValue), \(leftover.path)")
                    UninstallPathLine(
                        title: leftover.category.rawValue, path: leftover.path,
                        note: leftover.note, sizeBytes: leftover.sizeBytes, showsFinder: leftover.isReportOnly
                    )
                }
            }
        }
    }
}

private struct UninstallPathLine: View {
    let title: String
    let path: String
    let note: String?
    var sizeBytes: Int64 = 0
    var showsFinder = false

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(scale.rowMeta)
                        .foregroundStyle(AppTheme.textPrimary)
                    if let note {
                        Text(note)
                            .font(scale.rowMeta)
                            .foregroundStyle(AppTheme.warning)
                            .help(note)
                    }
                }
                .lineLimit(1)
                Text(path)
                    .font(scale.logMono)
                    .foregroundStyle(AppTheme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(path)
            }
            Spacer(minLength: 8)
            if sizeBytes > 0 {
                Text(ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file))
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.textSecondary)
            }
            if showsFinder {
                IconActionButton(systemImage: "folder", help: "Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
            }
        }
    }
}

#if DEBUG
struct AppUninstallSheet_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            AppUninstallSheet(viewModel: model(outcomes: []))
                .previewDisplayName("Confirm")
            AppUninstallSheet(viewModel: model(outcomes: SnapshotFixtures.uninstallOutcomes))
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
