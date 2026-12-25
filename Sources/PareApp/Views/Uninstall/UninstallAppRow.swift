import AppKit
import PareCore
import SwiftUI

// MARK: - Choice menu

struct UninstallChoiceMenu: View {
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

// MARK: - App row

/// One app of the uninstall task: its state and next step; opened, what happens to its files.
struct UninstallAppRow<Details: View>: View {
    let item: AppUninstallItem
    let icon: NSImage
    let outcome: AppUninstallOutcome?
    let state: UninstallRowState
    let isEditable: Bool
    /// False when opening would show nothing, so no chevron is drawn.
    let canOpen: Bool
    let isOpen: Bool
    let onToggle: () -> Void
    let onChoice: (UninstallChoice) -> Void
    let nextStep: UninstallNextStep
    let systemFiles: SystemFilesSection
    @ViewBuilder var details: () -> Details

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
            HStack(spacing: scale.space(10)) {
                openButton
                Image(nsImage: icon)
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
                        // A path may be cut; a reason never is.
                        .lineLimit(isReason ? nil : 2)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(item.app.path)
                }
                Spacer(minLength: 8)
                trailing
            }
            nextStep
            systemFiles
            if case .undone(let undone) = state { UninstallUndoLines(undone: undone) }
            if canOpen, isOpen { details() }
        }
        .padding(scale.space(AppTheme.Spacing.md))
        .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous))
    }

    private var stateText: String? { state.text(undoSaveFailed: outcome?.result?.undoSaveError != nil) }

    private var detail: String {
        if let reason = stateText ?? outcome?.message ?? item.stateText { return reason }
        return canOpen && !isOpen ? item.summary : item.app.path
    }

    private var isReason: Bool { stateText != nil || outcome != nil || item.stateText != nil }

    private var detailColor: Color {
        switch state {
        case .waiting, .working, .stopped: return AppTheme.textSecondary
        case .undone(let undone): return undone.isComplete ? AppTheme.success : AppTheme.warning
        case .review, .outcome: break
        }
        if let outcome { return outcome.isClean ? AppTheme.success : AppTheme.warning }
        return item.stateText == nil ? AppTheme.textSecondary : AppTheme.warning
    }

    @ViewBuilder
    private var openButton: some View {
        if canOpen {
            Button(action: onToggle) {
                Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                    .font(scale.font(11, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("\(isOpen ? "Hide" : "Show") files of \(item.app.name)")
        } else {
            // Keeps the icons of all rows in one line.
            Color.clear.frame(width: 16, height: 16)
        }
    }

    /// The mark of a state the text already names.
    private var mark: (symbol: String, color: Color)? {
        switch state {
        case .waiting: return ("circle", AppTheme.textTertiary)
        case .stopped: return ("minus.circle", AppTheme.textSecondary)
        case .undone(let undone):
            return undone.isComplete
                ? ("arrow.uturn.backward.circle.fill", AppTheme.success)
                : ("exclamationmark.triangle.fill", AppTheme.warning)
        case .outcome:
            guard let outcome else { return nil }
            return outcome.isClean
                ? ("checkmark.circle.fill", AppTheme.success) : ("exclamationmark.triangle.fill", AppTheme.warning)
        case .review, .working: return nil
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if let mark {
            Image(systemName: mark.symbol)
                .foregroundStyle(mark.color)
                .accessibilityHidden(true)
        } else if case .working(let text) = state {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(text)
        } else if !item.isChecked {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("Checking leftovers")
        } else if item.canProceed {
            Text(ScanReportPresenter.formatExactBytes(item.totalBytes))
                .font(scale.font(12, weight: .semibold, design: .rounded))
                .foregroundStyle(AppTheme.textPrimary)
        }
        if isEditable {
            UninstallChoiceMenu(title: item.choiceTitle, label: "Data of \(item.app.name)", onSelect: onChoice)
        }
    }
}
