import PareCore
import SwiftUI

/// Coaching card when Full Disk Access looks missing or a scan returned ~0 reclaimable.
struct FullDiskAccessCard: View {
    enum Style {
        /// Missing FDA — primary coaching.
        case fullDiskAccess
        /// Scan finished with nothing reclaimable (may still mention FDA).
        case emptyScan(fullDiskAccessLikelyMissing: Bool)
        /// User granted FDA after a scan that ran without it — need a fresh scan.
        case permissionsUpdatedNeedsRescan
        /// Settings, when no protected folder could tell either way.
        case unclear
        /// Settings, with access on.
        case granted
    }

    let style: Style
    @ObservedObject var permissions: PermissionCoachingModel
    /// "Couldn't read Chrome and Desktop." after a scan; replaces the general reason on the main card.
    var unreadPlaces: String?
    var onDismiss: (() -> Void)?
    var onRescan: (() -> Void)?

    /// macOS would quit Pare in the middle of it.
    @Environment(\.workCutByQuitting) private var runningWork
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        GlassCard(padding: AppTheme.Spacing.lg) {
            // Actions use the full card width below the icon row, so they fit on one line.
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous)
                            .fill(iconBackground)
                            .frame(width: 40, height: 40)
                        Image(systemName: iconName)
                            .font(scale.font(17, weight: .semibold))
                            .foregroundStyle(iconColor)
                    }
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: showsSteps ? 10 : 6) {
                        Text(title)
                            .font(scale.font(14, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)

                        if showsSteps {
                            stepsBlock
                        } else {
                            caption(detail)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                actionButtons
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var stepsBlock: some View {
        if let lead { caption(lead) }
        FullDiskAccessSteps(
            steps: FullDiskAccessGuide.steps(appFolder: permissions.appLocation),
            openTitle: FullDiskAccessGuide.openButtonTitle(for: permissions.flow),
            waitingFor: runningWork,
            onOpen: { permissions.openSystemSettings() },
            onShowInFinder: showsFinderButton ? { permissions.showAppInFinder() } : nil
        )
        caption(FullDiskAccessGuide.chooseFoldersNote)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(scale.caption)
            .foregroundStyle(AppTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var actionButtons: some View {
        // Prefer a single row; only wrap if the window is truly narrow.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                actionButtonViews
            }
            FlowLayout(spacing: 8, lineSpacing: 8, alignment: .leading) {
                actionButtonViews
            }
        }
    }

    @ViewBuilder
    private var actionButtonViews: some View {
        if offersGuide, permissions.flow == .addManually {
            stepsToggle
        } else if showsOpenSettings {
            FullDiskAccessOpenButton(
                title: FullDiskAccessGuide.openButtonTitle(for: permissions.flow),
                waitingFor: runningWork,
                action: { permissions.openSystemSettings() }
            )
        }
        if let onRescan, showsRescan {
            SecondaryActionButton(title: "Rescan", systemImage: "arrow.clockwise") {
                onRescan()
            }
        }
        if let onDismiss {
            SecondaryActionButton(title: FullDiskAccessGuide.notNowTitle, action: onDismiss)
                .help("Scanning works without it, with fewer results.")
        }
    }

    private var stepsToggle: some View {
        let isOpen = permissions.stepsOpen
        return SecondaryActionButton(
            title: isOpen ? FullDiskAccessGuide.hideStepsTitle : FullDiskAccessGuide.showStepsTitle,
            systemImage: "list.number",
            role: .accent
        ) {
            permissions.setStepsOpen(!isOpen)
        }
        .accessibilityLabel(isOpen ? "Hide steps" : "Show steps")
        .accessibilityValue(isOpen ? "expanded" : "collapsed")
    }

    /// Styles that tell the user how to turn access on.
    private var offersGuide: Bool {
        switch style {
        case .fullDiskAccess, .unclear, .emptyScan(true):
            return true
        case .emptyScan(false), .permissionsUpdatedNeedsRescan, .granted:
            return false
        }
    }

    private var showsSteps: Bool {
        offersGuide && permissions.showsSteps
    }

    private var showsFinderButton: Bool {
        if case .folder = permissions.appLocation { return true }
        return false
    }

    private var title: String {
        switch style {
        case .fullDiskAccess:
            return FullDiskAccessGuide.title
        case .emptyScan(let missing):
            return missing ? "Scan looks empty" : "Nothing reclaimable right now"
        case .permissionsUpdatedNeedsRescan:
            return "Permissions updated — rescan"
        case .unclear, .granted:
            return "Full Disk Access"
        }
    }

    /// What stays above the open steps; the main card needs only what the scan could not read.
    private var lead: String? {
        switch style {
        case .fullDiskAccess:
            return unreadPlaces
        case .emptyScan(true):
            return "Full Disk Access is probably off."
        case .unclear:
            return "Unclear. If scans look empty, follow the five steps."
        case .emptyScan(false), .permissionsUpdatedNeedsRescan, .granted:
            return nil
        }
    }

    private var detail: String {
        let guideLine = FullDiskAccessGuide.guideLine(for: permissions.flow)
        switch style {
        case .fullDiskAccess:
            return "\(unreadPlaces ?? FullDiskAccessGuide.reason) \(guideLine)"
        case .emptyScan(let missing):
            if missing {
                return "Full Disk Access is probably off. \(guideLine)"
            }
            return "No safe items found; project paths in Settings can find more."
        case .permissionsUpdatedNeedsRescan:
            return "This scan ran before Full Disk Access was on."
        case .unclear:
            switch permissions.flow {
            case .listed: return "Unclear. If scans look empty, turn on Pare in the list, then reopen it."
            case .addManually: return "Unclear. If scans look empty, follow the five steps."
            }
        case .granted:
            return "Granted."
        }
    }

    private var showsOpenSettings: Bool {
        switch style {
        case .fullDiskAccess, .unclear, .granted:
            return true
        case .emptyScan(let missing):
            return missing
        case .permissionsUpdatedNeedsRescan:
            return false
        }
    }

    private var showsRescan: Bool {
        switch style {
        case .fullDiskAccess, .emptyScan, .permissionsUpdatedNeedsRescan:
            return true
        case .unclear, .granted:
            return false
        }
    }

    private var iconName: String {
        switch style {
        case .fullDiskAccess, .unclear, .granted:
            return "lock.shield"
        case .emptyScan(let missing):
            return missing ? "exclamationmark.shield" : "checkmark.circle"
        case .permissionsUpdatedNeedsRescan:
            return "arrow.clockwise.circle"
        }
    }

    private var iconColor: Color {
        switch style {
        case .fullDiskAccess, .emptyScan(true), .permissionsUpdatedNeedsRescan:
            return AppTheme.warning
        case .emptyScan(false), .granted:
            return AppTheme.success
        case .unclear:
            return AppTheme.accent
        }
    }

    private var iconBackground: Color {
        iconColor.opacity(0.16)
    }
}
