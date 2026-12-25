import AppKit
import Foundation
import SwiftUI
import PareCore

struct ScanDashboardView: View {
    @ObservedObject var viewModel: ScanDashboardViewModel
    @ObservedObject var volume: VolumeUsageModel
    @ObservedObject var exclusions: ExclusionListViewModel
    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.runningTaskLabel) private var runningTask
    @State private var showSettings = false
    @State private var showProjectPaths = false
    @State private var resultsAppeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // Background comes from the shell; keep transparent fill for transitions.
            Color.clear

            if viewModel.screen == .start {
                HeroScanView(viewModel: viewModel, volume: volume, onOpenSettings: openExclusions)
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                resultsScroll
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // No global animations on the results tree — they re-run during scroll and lag hard.
        .sheet(item: $viewModel.pendingCleanup, onDismiss: {
            viewModel.cancelPendingCleanup()
        }) { pending in
            let config: CleanConfirmationSheet.Config = {
                switch pending {
                case .quick: return quickCleanConfig
                case .deep: return deepCleanConfig
                case .selected, .diskReview: return selectedCleanConfig
                }
            }()
            CleanConfirmationSheet(
                config: config,
                busyLabel: runningTask,
                onCancel: { viewModel.cancelPendingCleanup() },
                onConfirm: { viewModel.confirmPendingCleanup() }
            )
        }
        .sheet(isPresented: $showSettings) {
            ExclusionListView(viewModel: exclusions)
        }
        // An alert, because the row can be far below a banner at the top.
        .alert("Exclusion not saved", isPresented: Binding(
            get: { viewModel.exclusionError != nil }, set: { if !$0 { viewModel.exclusionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.exclusionError ?? "")
        }
        .sheet(isPresented: $showProjectPaths) {
            ProjectScanPathsView()
        }
        // Stay mounted for both hero and results so FDA re-probes after System Settings.
        .onAppear {
            viewModel.refreshPermissionCoaching()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            viewModel.refreshPermissionCoaching()
        }
    }

    private var resultsScroll: some View {
        ScrollView {
            // Single lazy stack — nested LazyVStacks inside a VStack defeat laziness
            // and measure every expanded folder row up front (main-thread scroll lag).
            LazyVStack(spacing: AppTheme.Spacing.xl, pinnedViews: []) {
                // Kept in one stack with the rows, so the card stays put when the new results arrive.
                cleanupStatusBanner
                if viewModel.screen == .afterClean {
                    updatingResultsRow
                } else {
                    resultCards
                }
            }
            .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
            .padding(.top, AppTheme.Spacing.pageVertical)
            // Room for the floating action bar so the last card never hides under it.
            .padding(.bottom, scale.space(112))
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .bottom) {
            if viewModel.screen == .results {
                CleanActionBar(viewModel: viewModel)
                    .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                    .padding(.bottom, AppTheme.Spacing.lg)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear {
            volume.refresh()
            MotionPolicy.perform(AppTheme.Motion.reveal, reduceMotion: reduceMotion) { resultsAppeared = true }
        }
        .onChange(of: viewModel.state) { _ in volume.refresh() }
    }

    @ViewBuilder
    private var resultCards: some View {
        ScanSummaryHero(
            viewModel: viewModel,
            volume: volume,
            onManageExclusions: openExclusions,
            onManageProjectPaths: { showProjectPaths = true }
        )
        .modifier(RevealOnAppear(appeared: resultsAppeared, index: 0))
        DiagnosticsBlock(lines: DiagnosticLine.lines(from: viewModel.latestFindingsSnapshot)) { action in
            DiagnosticActionPerformer(reveal: { viewModel.revealInFinder(path: $0) }).perform(action)
        }
        permissionCoachingSection
        scanWarningsSection
        deviceBackupsSection
        categoryBrowser
            .modifier(RevealOnAppear(appeared: resultsAppeared, index: 1))
    }

    /// Under the result card while the rows are gone: the rescan, or a way to start it again.
    private var updatingResultsRow: some View {
        HStack(spacing: 10) {
            if viewModel.isScanning {
                ProgressView().controlSize(.small)
                Text("Updating results…")
                SecondaryActionButton(title: "Cancel", systemImage: "xmark") { viewModel.cancelScan() }
            } else {
                Text("Scan again to see what is left.")
                SecondaryActionButton(title: "Scan", systemImage: "sparkles") { viewModel.runScan() }
            }
        }
        .font(scale.body)
        .foregroundStyle(AppTheme.textSecondary)
        .frame(maxWidth: .infinity)
    }

    private func openExclusions() {
        exclusions.load()
        showSettings = true
    }

    @ViewBuilder
    private var scanWarningsSection: some View {
        if !viewModel.shownScanWarnings.isEmpty {
            GlassCard {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(viewModel.shownScanWarnings.enumerated()), id: \.offset) { _, warning in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(scale.font(12, weight: .semibold))
                                .foregroundStyle(AppTheme.warning)
                            Text(warning)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(AppTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var permissionCoachingSection: some View {
        if viewModel.showFullDiskAccessBanner {
            FullDiskAccessCard(
                style: .fullDiskAccess,
                permissions: viewModel.permissions,
                isCleanRunning: viewModel.isCleaning || viewModel.isUndoing,
                unreadPlaces: viewModel.unreadablePlaces.sentence,
                onDismiss: { viewModel.dismissFullDiskAccessBanner() },
                onRescan: { viewModel.runScan(forceRescan: true) }
            )
        } else if viewModel.showEmptyScanCoaching {
            FullDiskAccessCard(
                style: emptyScanCardStyle,
                permissions: viewModel.permissions,
                isCleanRunning: viewModel.isCleaning || viewModel.isUndoing,
                onRescan: { viewModel.runScan(forceRescan: true) }
            )
        }
    }

    private var emptyScanCardStyle: FullDiskAccessCard.Style {
        switch viewModel.emptyScanCoachingStyle {
        case .likelyMissingFDA:
            return .emptyScan(fullDiskAccessLikelyMissing: true)
        case .permissionsUpdatedNeedsRescan:
            return .permissionsUpdatedNeedsRescan
        case .genuinelyEmpty:
            return .emptyScan(fullDiskAccessLikelyMissing: false)
        }
    }

    @ViewBuilder
    private var deviceBackupsSection: some View {
        if !viewModel.deviceBackupFindings.isEmpty {
            DeviceBackupsCard(viewModel: viewModel)
        }
    }

    @ViewBuilder
    private var cleanupStatusBanner: some View {
        switch viewModel.cleanupState {
        case .idle, .confirming:
            EmptyView()

        case .cleaning:
            StatusBanner(kind: .progress, title: CleanupProgressText.cleaning)

        case .done:
            CleanResultCard(
                outcome: viewModel.cleanup.lastOutcome ?? .empty,
                canUndo: viewModel.canUndo,
                onUndo: { viewModel.undoLastCleanup() },
                onOpenTrash: { TrashOpener().openTrash() },
                historySaveFailed: viewModel.cleanup.transactionSaveError != nil,
                reclaim: viewModel.cleanup.lastReclaim,
                onDismiss: { viewModel.dismissCleanupResult() }
            )
            .transition(.scale(scale: 0.96).combined(with: .opacity))

        case .undoing:
            StatusBanner(kind: .progress, title: CleanupProgressText.undoing)

        case .undone(let restoredCount, let failedCount):
            UndoneBanner(
                title: CleanupProgressText.undone(restored: restoredCount, failed: failedCount),
                detail: viewModel.cleanup.undoReport?.detail,
                hasFailures: failedCount > 0,
                onRetry: viewModel.canUndo ? { viewModel.undoLastCleanup() } : nil,
                onDismiss: { viewModel.dismissCleanupResult() }
            )

        case .error(let message):
            StatusBanner(
                kind: .error,
                title: message,
                onDismiss: { viewModel.dismissCleanupResult() }
            )
        }
    }

    // MARK: - Browse by category (folder-only, no per-file children)

    private var categoryBrowser: some View {
        let ownerView = viewModel.isOwnerViewEnabled
        return GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(ownerView ? "What to clean" : "Browse by category")
                    .font(scale.sectionTitle)
                    .foregroundStyle(AppTheme.textPrimary)

                if let feedback = viewModel.revealFeedback {
                    StatusBanner(kind: .warning, title: feedback, style: .inline)
                }

                if viewModel.summaries.isEmpty {
                    EmptyStateView(
                        icon: "tray",
                        title: "No scan results yet",
                        message: CleanListView.emptyMessage(grouped: ownerView),
                        layout: .inline
                    )
                } else if ownerView {
                    CleanListView(viewModel: viewModel)
                } else {
                    CategoryBrowserList(viewModel: viewModel)
                }

                if let growth = viewModel.growthSinceLastScan {
                    Text(growth)
                        .font(scale.caption)
                        .foregroundStyle(AppTheme.textTertiary)
                        .lineLimit(2)
                }
            }
        }
    }
}
