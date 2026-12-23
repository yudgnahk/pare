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
    }

    static let openSettingsTitle = "Open System Settings"
    static let steps = "Turn on Pare, then reopen it."

    let style: Style
    var onOpenSettings: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onRescan: (() -> Void)?

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        GlassCard(padding: AppTheme.Spacing.lg) {
            // Icon + copy on the first row; actions use the *full* card width below so
            // three secondary buttons fit on one line (they wrap when squeezed beside the icon).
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

                    VStack(alignment: .leading, spacing: 6) {
                        Text(title)
                            .font(scale.font(14, weight: .semibold))
                            .foregroundStyle(AppTheme.textPrimary)

                        Text(detail)
                            .font(scale.caption)
                            .foregroundStyle(AppTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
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
        if showsOpenSettings, let onOpenSettings {
            SecondaryActionButton(
                title: Self.openSettingsTitle,
                systemImage: "lock.shield",
                role: .accent,
                action: onOpenSettings
            )
        }
        if let onRescan, showsRescan {
            SecondaryActionButton(title: "Rescan", systemImage: "arrow.clockwise") {
                onRescan()
            }
        }
        if let onDismiss {
            SecondaryActionButton(title: "Dismiss", action: onDismiss)
        }
    }

    private var title: String {
        switch style {
        case .fullDiskAccess:
            return "Full Disk Access recommended"
        case .emptyScan(let missing):
            return missing ? "Scan looks empty" : "Nothing reclaimable right now"
        case .permissionsUpdatedNeedsRescan:
            return "Permissions updated — rescan"
        }
    }

    private var detail: String {
        switch style {
        case .fullDiskAccess:
            return "Without it, Pare misses many caches and developer folders. \(Self.steps)"
        case .emptyScan(let missing):
            if missing {
                return "Full Disk Access is probably off. \(Self.steps)"
            }
            return "No safe items found; project paths in Settings can find more."
        case .permissionsUpdatedNeedsRescan:
            return "This scan ran before Full Disk Access was on."
        }
    }

    private var showsOpenSettings: Bool {
        switch style {
        case .fullDiskAccess:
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
        }
    }

    private var iconName: String {
        switch style {
        case .fullDiskAccess:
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
        case .emptyScan(false):
            return AppTheme.success
        }
    }

    private var iconBackground: Color {
        iconColor.opacity(0.16)
    }
}
