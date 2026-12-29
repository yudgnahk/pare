import SwiftUI
import PareCore

/// Results hero: disk ring with the selected share, the selected size, what is left to review, controls.
struct ScanSummaryHero: View {
    @ObservedObject var viewModel: ScanDashboardViewModel
    @ObservedObject var volume: VolumeUsageModel
    let onManageExclusions: () -> Void
    let onManageProjectPaths: () -> Void
    /// Opens the largest category with Review rows; ticks nothing.
    var onShowReview: () -> Void = {}

    @Environment(\.pareDisplayScale) private var scale

    private var selectedShareOfDisk: Double {
        volume.usage?.fraction(of: viewModel.selectedCandidatesBytes) ?? 0
    }

    var body: some View {
        GlassCard(padding: scale.space(AppTheme.Spacing.xl), cornerRadius: AppTheme.Radius.hero) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: scale.space(AppTheme.Spacing.xl)) {
                    ring
                    summary
                    Spacer(minLength: 0)
                    controls
                }
                VStack(alignment: .leading, spacing: AppTheme.Spacing.lg) {
                    HStack(spacing: AppTheme.Spacing.lg) {
                        ring
                        summary
                    }
                    controls
                }
            }
        }
        .background(heroGlow)
    }

    private var ring: some View {
        DiskUsageRing(
            usedFraction: volume.usage?.usedFraction ?? 0,
            reclaimableFraction: selectedShareOfDisk,
            diameter: scale.space(AppTheme.Control.summaryRing),
            lineWidth: scale.space(12)
        ) {
            VStack(spacing: 0) {
                Text(percentText)
                    .font(scale.font(22, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.warmText)
                Text("of disk")
                    .font(scale.font(11, weight: .medium))
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Selection is \(percentText) of the disk")
    }

    private var percentText: String {
        let percent = selectedShareOfDisk * 100
        return percent > 0 && percent < 1 ? "<1%" : "\(Int(percent.rounded()))%"
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(eyebrow)
                .font(scale.eyebrow)
                .tracking(1.1)
                .foregroundStyle(viewModel.isScanning ? AppTheme.accentText : AppTheme.textTertiary)
                .lineLimit(1)

            headline

            if let line = viewModel.heroReviewLine {
                Button(action: onShowReview) {
                    HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.xs)) {
                        Text(line)
                        Image(systemName: "chevron.right").font(scale.font(10, weight: .semibold))
                    }
                    .font(scale.body)
                    .foregroundStyle(AppTheme.accentText)
                    .lineLimit(1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(viewModel.heroReviewHelp)
                .accessibilityLabel(line)
                .accessibilityHint(viewModel.heroReviewHelp)
            }
        }
        .frame(minWidth: 280, alignment: .leading)
    }

    @ViewBuilder
    private var headline: some View {
        if viewModel.selectedCandidatesCount > 0 {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                CountingBytesText(bytes: viewModel.selectedCandidatesBytes, font: scale.display)
                    .minimumScaleFactor(0.6)
                Text("selected")
                    .font(scale.font(20, weight: .semibold, design: .rounded))
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
        } else {
            Text(viewModel.heroEmptyTitle)
                .font(scale.headlineTitle)
                .foregroundStyle(AppTheme.textPrimary)
        }
    }

    private var eyebrow: String {
        if viewModel.isScanning { return "RESCANNING…" }
        guard let date = viewModel.lastScanDate else { return "SCAN RESULTS" }
        return "SCANNED \(viewModel.formattedDate(date).uppercased())"
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if viewModel.isScanning {
                ProgressView().controlSize(.small)
                SecondaryActionButton(title: "Cancel", systemImage: "xmark") { viewModel.cancelScan() }
            } else {
                SecondaryActionButton(title: "Rescan", systemImage: "sparkles", role: .accent) {
                    viewModel.runScan()
                }
                .help("Scan again using cached metadata where possible")
            }
            moreMenu
        }
        .fixedSize()
    }

    private var moreMenu: some View {
        Menu {
            Button {
                viewModel.runScan(forceRescan: true)
            } label: {
                Label("Force Full Rescan", systemImage: "arrow.clockwise")
            }
            .disabled(viewModel.isScanning)
            Divider()
            Button(action: onManageExclusions) {
                Label("Excluded Paths…", systemImage: "eye.slash")
            }
            Button(action: onManageProjectPaths) {
                Label("Project Scan Paths…", systemImage: "folder.badge.plus")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(scale.font(14, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: scale.space(AppTheme.Control.secondaryHeight), height: scale.space(AppTheme.Control.secondaryHeight))
                .background(AppTheme.Fill.hover, in: Circle())
                .overlay(Circle().strokeBorder(AppTheme.Hairline.strong, lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More scan options")
        .accessibilityLabel("More scan options")
    }

    private var heroGlow: some View {
        RadialGradient(
            colors: [AppTheme.warm.opacity(0.14), .clear],
            center: .topLeading,
            startRadius: 10,
            endRadius: 360
        )
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.hero, style: .continuous))
        .allowsHitTesting(false)
    }
}
