import AppKit
import PareCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var exclusions: ExclusionListViewModel
    /// The Full Disk Access button waits for a running clean or undo.
    @ObservedObject var cleanup: CleanupCoordinator
    @EnvironmentObject private var textZoom: TextZoomController
    @Environment(\.pareDisplayScale) private var scale
    /// Shared FDA state machine (same implementation the scan dashboard uses).
    @StateObject private var permissions = PermissionCoachingModel()
    @StateObject private var developerTools = DeveloperToolsViewModel()
    @State private var showExclusions = false
    @State private var showProjectPaths = false

    var body: some View {
        ModuleChrome(destination: .settings) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    fullDiskAccessCard

                    settingsCard(
                        title: "Excluded paths",
                        detail: "Scans and cleanup skip these.",
                        icon: "eye.slash",
                        actionTitle: "Manage…",
                        action: {
                            exclusions.load()
                            showExclusions = true
                        }
                    )

                    settingsCard(
                        title: "Project scan paths",
                        detail: "Extra folders to scan for projects.",
                        icon: "folder.badge.plus",
                        actionTitle: "Manage…",
                        action: { showProjectPaths = true }
                    )

                    DeveloperToolsCard(model: developerTools)

                    textSizeCard

                    aboutCard
                }
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                .padding(.top, AppTheme.Spacing.sm)
                .padding(.bottom, AppTheme.Spacing.pageVertical)
            }
        }
        .sheet(isPresented: $showExclusions) {
            ExclusionListView(viewModel: exclusions)
        }
        .sheet(isPresented: $showProjectPaths) {
            ProjectScanPathsView()
        }
        .onAppear { permissions.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissions.refresh()
        }
    }

    private var fullDiskAccessCard: some View {
        FullDiskAccessCard(
            style: fullDiskAccessStyle,
            permissions: permissions,
            isCleanRunning: cleanup.isCleaning || cleanup.isUndoing
        )
    }

    private var fullDiskAccessStyle: FullDiskAccessCard.Style {
        switch permissions.status {
        case .granted: return .granted
        case .denied: return .fullDiskAccess
        case .unknown: return .unclear
        }
    }

    private var textSizeCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                Label("Text size", systemImage: "textformat.size")
                    .font(scale.font(14, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .help("⌘+ / ⌘− / ⌘0")

                HStack(spacing: 12) {
                    SecondaryActionButton(
                        title: "Smaller",
                        systemImage: "minus",
                        isEnabled: textZoom.canZoomOut
                    ) {
                        textZoom.zoomOut()
                    }

                    Text(textZoom.percentLabel)
                        .font(scale.font(15, weight: .bold, design: .rounded))
                        .foregroundStyle(AppTheme.accent)
                        .frame(minWidth: 56)

                    SecondaryActionButton(
                        title: "Larger",
                        systemImage: "plus",
                        isEnabled: textZoom.canZoomIn
                    ) {
                        textZoom.zoomIn()
                    }

                    SecondaryActionButton(title: "Reset") {
                        textZoom.reset()
                    }
                }
            }
        }
    }

    private var aboutCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("About Pare")
                    .font(scale.font(14, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                    Text("Version \(version)")
                        .font(scale.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
        }
    }

    private func settingsCard(
        title: String,
        detail: String,
        icon: String,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        GlassCard {
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: AppTheme.Radius.row, style: .continuous)
                        .fill(AppTheme.accent.opacity(0.14))
                        .frame(width: 36, height: 36)
                    Image(systemName: icon)
                        .foregroundStyle(AppTheme.accent)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(scale.font(14, weight: .semibold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text(detail)
                        .font(scale.caption)
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                SecondaryActionButton(title: actionTitle, role: .accent, action: action)
            }
        }
    }
}
