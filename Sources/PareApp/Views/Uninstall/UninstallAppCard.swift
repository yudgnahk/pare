import SwiftUI
import AppKit
import PareCore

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

// MARK: - App card

/// One app of the uninstall task: its state, its next step and, opened, its leftovers.
struct UninstallAppCard: View {
    let item: AppUninstallItem
    let icon: NSImage
    let outcome: AppUninstallOutcome?
    let isCurrent: Bool
    let isEditable: Bool
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    let onChoice: (UninstallChoice) -> Void
    let onTick: (AppLeftover, Bool) -> Void
    let nextStep: UninstallNextStep

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                expandButton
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
            if isExpanded { details }
        }
        .padding(AppTheme.Spacing.md)
        .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous))
    }

    private var detail: String { outcome?.message ?? item.stateText ?? item.app.path }
    private var isReason: Bool { outcome != nil || item.stateText != nil }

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
            Text(ScanReportPresenter.formatExactBytes(item.totalBytes))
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
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title)
                        .font(scale.rowMeta)
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                        .fixedSize()
                    if let note {
                        Text(note)
                            .font(scale.rowMeta)
                            .foregroundStyle(AppTheme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(note)
                    }
                }
                Text(path)
                    .font(scale.logMono)
                    .foregroundStyle(AppTheme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(path)
            }
            Spacer(minLength: 8)
            if sizeBytes > 0 {
                Text(ScanReportPresenter.formatExactBytes(sizeBytes))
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
