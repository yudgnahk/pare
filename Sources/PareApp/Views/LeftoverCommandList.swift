import AppKit
import PareCore
import SwiftUI

/// Commands of removed apps: one button for all that Pare may move, a Terminal line for the rest.
struct LeftoverCommandList: View {
    @ObservedObject var model: LeftBehindViewModel
    let cancelQuestion: () -> Void
    @Environment(\.runningTaskLabel) private var runningTask
    @Environment(\.pareDisplayScale) private var scale
    /// The list lands when it was read, perhaps under a click.
    @State private var arming = ClickArming()

    /// Kept between the question's buttons and the window's edge when the page scrolls to it.
    private static let questionMargin = AppTheme.Spacing.card

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.md)) {
                header
                ForEach(model.commands) { status in
                    Divider().opacity(0.4)
                    LeftoverCommandRow(command: status.command, state: model.state(of: status))
                }
                if !model.terminalCommands.isEmpty {
                    Divider().opacity(0.4)
                    TerminalCommandRow(
                        title: LeftBehindText.terminalTitle, commands: model.terminalCommands, horizontalPadding: 0, lineLimit: nil
                    )
                }
            }
        }
        .id(MaintenanceViewModel.commandsQuestionID)
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
            if model.pendingRemoval != nil { title }
            InlineConfirm(
                isArmed: Binding(get: { model.pendingRemoval != nil }, set: { if !$0 { cancelQuestion() } }),
                question: LeftBehindText.question(count: model.pendingRemoval?.count ?? 0),
                details: LeftBehindText.removalDetails, confirmTitle: LeftBehindText.moveToTrash, waitingFor: runningTask,
                onConfirm: model.confirmRemoval
            ) {
                HStack(spacing: AppTheme.Spacing.md) {
                    title
                    Spacer(minLength: AppTheme.Spacing.sm)
                    moveButton
                }
            }
            .padding(.bottom, Self.questionMargin)
            .id(MaintenanceView.questionID(MaintenanceViewModel.commandsQuestionID))
            .padding(.bottom, -Self.questionMargin)
            if let note = model.removalNote {
                Text(note)
                    .font(scale.font(12, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var title: some View {
        Text(LeftBehindText.commands)
            .font(scale.rowTitle)
            .foregroundStyle(AppTheme.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var moveButton: some View {
        if !model.removing.isEmpty {
            SecondaryActionButton(title: LeftBehindText.movingToTrash, isLoading: true, role: .accent, action: {})
        } else if !model.removable.isEmpty {
            SecondaryActionButton(
                title: LeftBehindText.moveToTrash, systemImage: "trash", role: .accent, isEnabled: runningTask == nil,
                accessibilityName: "Move the commands to the Trash"
            ) { arming.press(model.requestRemoval) }
            .waits(for: runningTask, help: LeftBehindText.removalDetails.joined(separator: "\n"))
            .armsClicks(arming, for: model.removable.map(\.id))
        }
    }
}

private struct LeftoverCommandRow: View {
    let command: LeftoverCommand
    let state: LeftBehindViewModel.CommandState
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        HStack(spacing: AppTheme.Spacing.md) {
            LeftBehindLabel(systemImage: "terminal", title: command.name, detail: LeftBehindText.detail(of: command), note: note)
                .help(LeftBehindText.help(for: command))
            Spacer(minLength: AppTheme.Spacing.sm)
            if state == .trashed {
                Label(LeftBehindText.movedToTrash, systemImage: "checkmark.circle.fill")
                    .font(scale.font(12, weight: .semibold))
                    .foregroundStyle(AppTheme.success)
                    .help(LeftBehindText.restoreHelp)
            } else {
                SecondaryActionButton(
                    title: "Show in Finder", systemImage: "folder", accessibilityName: "Show \(command.name) in Finder"
                ) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: command.linkPath)])
                }
            }
        }
    }

    private var note: String? {
        switch state {
        case .listed(let note): return note
        case .stayed(let reason): return reason
        case .moving, .trashed: return nil
        }
    }
}
