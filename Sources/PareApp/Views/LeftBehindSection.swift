import AppKit
import PareCore
import SwiftUI

/// The last heading of Maintenance; nothing at all while both lists are empty.
struct LeftBehindSection: View {
    @ObservedObject var model: LeftBehindViewModel
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        if !model.isEmpty {
            VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
                Text(LeftBehindText.heading)
                    .font(scale.font(13, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: AppTheme.Spacing.lg) {
                    if !model.images.isEmpty {
                        list(LeftBehindText.images, model.images) { status in
                            DiskImageRow(image: status.image, state: model.state(of: status)) { model.eject(status) }
                        }
                    }
                    if !model.commands.isEmpty {
                        list(LeftBehindText.commands, model.commands) { LeftoverCommandRow(command: $0) }
                    }
                }
            }
        }
    }

    private func list<Item: Identifiable, Row: View>(
        _ title: String, _ items: [Item], @ViewBuilder row: @escaping (Item) -> Row
    ) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.md)) {
                Text(title)
                    .font(scale.rowTitle)
                    .foregroundStyle(AppTheme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(items) { item in
                    Divider().opacity(0.4)
                    row(item)
                }
            }
        }
    }
}

// MARK: - Rows

private struct DiskImageRow: View {
    let image: OpenDiskImage
    let state: LeftBehindViewModel.RowState
    let onEject: () -> Void
    @Environment(\.runningTaskLabel) private var runningTask
    @Environment(\.pareDisplayScale) private var scale
    /// The rows land above others when the check ends, perhaps under a click.
    @State private var arming = ClickArming()

    var body: some View {
        HStack(spacing: AppTheme.Spacing.md) {
            LeftBehindLabel(
                systemImage: "externaldrive", title: image.name, detail: LeftBehindText.detail(of: image), note: note,
                noteHelp: isHeld ? LeftBehindText.checkAgain : nil
            )
            .help(LeftBehindText.help(for: image))
            Spacer(minLength: AppTheme.Spacing.sm)
            trailing
        }
    }

    private var isHeld: Bool {
        if case .held = state { return true }
        return false
    }

    private var note: String? {
        switch state {
        case .ready(let note): return note
        case .held(let reason): return reason
        case .ejecting, .ejected: return nil
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch state {
        case .ready:
            SecondaryActionButton(
                title: "Eject", systemImage: "eject.fill", role: .accent, isEnabled: runningTask == nil,
                accessibilityName: "Eject \(image.name)"
            ) { arming.press(onEject) }
            .waits(for: runningTask, help: LeftBehindText.ejectHelp(for: image))
            .armsClicks(arming)
        case .ejecting:
            SecondaryActionButton(
                title: "Ejecting…", isLoading: true, role: .accent, accessibilityName: "Ejecting \(image.name)", action: {}
            )
        case .ejected:
            Label("Ejected", systemImage: "checkmark.circle.fill")
                .font(scale.font(12, weight: .semibold))
                .foregroundStyle(AppTheme.success)
                .help("The file \(image.fileName) stays.")
        case .held:
            EmptyView()
        }
    }
}

private struct LeftoverCommandRow: View {
    let command: LeftoverCommand

    var body: some View {
        HStack(spacing: AppTheme.Spacing.md) {
            LeftBehindLabel(
                systemImage: "terminal", title: command.name, detail: LeftBehindText.detail(of: command)
            )
            .help(LeftBehindText.help(for: command))
            Spacer(minLength: AppTheme.Spacing.sm)
            SecondaryActionButton(
                title: "Show in Finder", systemImage: "folder", accessibilityName: "Show \(command.name) in Finder"
            ) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: command.linkPath)])
            }
        }
    }
}

private struct LeftBehindLabel: View {
    let systemImage: String
    let title: String
    let detail: String
    var note: String?
    var noteHelp: String?
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        HStack(spacing: AppTheme.Spacing.md) {
            Image(systemName: systemImage)
                .font(scale.font(14, weight: .medium))
                .foregroundStyle(AppTheme.accent)
                .frame(width: scale.space(20))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(scale.font(13, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let note {
                    Text(note)
                        .font(scale.font(12, weight: .medium))
                        .foregroundStyle(AppTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(noteHelp ?? "")
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
