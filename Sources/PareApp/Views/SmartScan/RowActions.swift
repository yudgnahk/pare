import SwiftUI

/// Per-row extras for Smart Scan folder rows: last-write label, held-back members and exclusion.
struct RowActions: Equatable, Sendable {
    /// "Last written 45 days ago"; nil for held rows, whose subtitle already says why.
    var activityText: String? = nil
    /// Recently written members of a partly held row; ticked only from this row's menu.
    var heldCount: Int = 0
    var heldSelected: Bool = false
    var onToggleHeld: (@MainActor @Sendable () -> Void)? = nil
    var onExclude: (@MainActor @Sendable () -> Void)? = nil

    nonisolated static func == (lhs: RowActions, rhs: RowActions) -> Bool {
        lhs.activityText == rhs.activityText && lhs.heldCount == rhs.heldCount
            && lhs.heldSelected == rhs.heldSelected
            && (lhs.onToggleHeld == nil) == (rhs.onToggleHeld == nil)
            && (lhs.onExclude == nil) == (rhs.onExclude == nil)
    }
}

extension ScanDashboardViewModel {
    func rowActions(folderId: String) -> RowActions {
        RowActions(
            activityText: activityText(forFolderId: folderId),
            heldCount: heldMemberCount(forFolderId: folderId),
            heldSelected: areHeldMembersSelected(forFolderId: folderId),
            onToggleHeld: { [weak self] in self?.toggleHeldMembers(forFolderId: folderId) },
            onExclude: { [weak self] in self?.excludeRow(folderId: folderId) }
        )
    }
}

/// Size, with the row's last-write label underneath when known.
struct RowSizeText: View {
    let sizeText: String
    let activityText: String?
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(sizeText)
                .font(scale.font(13, weight: .bold, design: .rounded))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
            if let activityText {
                Text(activityText)
                    .font(scale.micro)
                    .foregroundStyle(AppTheme.textTertiary)
                    .lineLimit(1)
            }
        }
        .layoutPriority(1)
    }
}

/// Folder button at the end of a row.
struct RevealButton: View {
    let title: String
    let canReveal: Bool
    let action: () -> Void
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        Button(action: action) {
            Image(systemName: "folder")
                .font(scale.font(12, weight: .semibold))
                .foregroundStyle(canReveal ? AppTheme.accent : AppTheme.textTertiary)
        }
        .buttonStyle(.plain)
        .disabled(!canReveal)
        .help("Show folder in Finder")
        .accessibilityLabel("Show \(title) in Finder")
    }
}

extension View {
    /// Padding, panel and context menu of a folder row.
    func folderRowChrome(verticalPadding: CGFloat, menu: RowContextMenu) -> some View {
        padding(.horizontal, 10)
            .padding(.vertical, verticalPadding)
            .background(
                RoundedRectangle(cornerRadius: AppTheme.Radius.sm, style: .continuous)
                    .fill(AppTheme.panelSecondary.opacity(0.55))
            )
            .contextMenu { menu }
    }
}

/// Shared context menu for folder rows: select, reveal, held members, exclude.
struct RowContextMenu: View {
    let isSelectable: Bool
    let isSelected: Bool
    let canReveal: Bool
    let actions: RowActions
    let onToggle: () -> Void
    let onReveal: () -> Void

    var body: some View {
        if isSelectable {
            Button(action: onToggle) {
                Label(isSelected ? "Deselect Folder" : "Select Folder", systemImage: "checkmark.circle")
            }
        }
        if actions.heldCount > 0, let onToggleHeld = actions.onToggleHeld {
            Button(action: onToggleHeld) {
                Label(
                    ScanDashboardViewModel.heldMembersMenuTitle(count: actions.heldCount, selected: actions.heldSelected),
                    systemImage: "clock.arrow.circlepath"
                )
            }
        }
        Button(action: onReveal) {
            Label("Show in Finder", systemImage: "folder")
        }
        .disabled(!canReveal)
        if let onExclude = actions.onExclude {
            Divider()
            Button(action: onExclude) {
                Label("Exclude from Scans", systemImage: "eye.slash")
            }
        }
    }
}
