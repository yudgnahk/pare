import PareCore
import SwiftUI

/// What the buttons of the system files guide do; every one only opens something.
struct SystemFilesActions {
    let onOpenUninstaller: () -> Void
    let onShowInFinder: () -> Void
    let onShowFile: (SystemItem) -> Void
    let onOpenLoginItems: () -> Void
}

/// Files in `/Library` that Pare shows and never moves: a warning in Review, the guided steps in Result.
struct SystemFilesSection: View {
    let appName: String
    let mode: SystemFilesMode
    /// Nil while the files are being read.
    let guide: SystemFilesGuide?
    let actions: SystemFilesActions

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        switch mode {
        case .hidden: EmptyView()
        case .review, .quiet: warningLine
        case .result: steps
        }
    }

    // MARK: - Review

    private var warningLine: some View {
        let uninstaller = mode == .review ? guide?.uninstaller : nil
        return HStack(spacing: scale.space(AppTheme.Spacing.sm)) {
            text(mode == .review ? SystemFilesText.reviewLine(uninstaller: uninstaller) : SystemFilesText.warning, AppTheme.warning)
            if let uninstaller { uninstallerButton(uninstaller) }
        }
    }

    private func uninstallerButton(_ uninstaller: VendorUninstaller) -> some View {
        SecondaryActionButton(title: SystemFilesText.openUninstaller, action: actions.onOpenUninstaller)
            .help("Opens \(uninstaller.url.path)")
    }

    // MARK: - Result

    private var steps: some View {
        VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
            heading
            if let guide {
                ForEach(guide.items) { row($0, in: guide) }
                let listed = SystemFilesText.steps(of: guide)
                ForEach(Array(listed.enumerated()), id: \.offset) { index, step in
                    // One step alone is not a list.
                    stepLine(number: listed.count > 1 ? index + 1 : nil, step, in: guide)
                }
                if SystemFilesText.offersLoginItems(guide) { loginItemsLine }
                if !guide.owned.isEmpty { text(SystemFilesText.undo, AppTheme.textSecondary) }
            } else {
                text(SystemFilesText.checking, AppTheme.textSecondary)
            }
        }
        .padding(.leading, scale.space(26))
        .padding(.vertical, scale.space(AppTheme.Spacing.xs))
    }

    private var heading: some View {
        let words = guide.map(SystemFilesText.heading) ?? (title: SystemFilesText.title, detail: SystemFilesText.cantMove)
        return HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.sm)) {
            Text(words.title)
                .font(scale.eyebrow)
                .foregroundStyle(guide?.allOwnedGone == true ? AppTheme.success : AppTheme.textSecondary)
                .accessibilityAddTraits(.isHeader)
            if let detail = words.detail { text(detail, AppTheme.textSecondary) }
        }
    }

    private func row(_ item: SystemItem, in guide: SystemFilesGuide) -> some View {
        let status = SystemFilesText.status(of: item, in: guide, appName: appName)
        let isThere = !guide.gone.contains(item.path)
        return HStack(spacing: scale.space(AppTheme.Spacing.sm)) {
            UninstallPathLine(
                title: SystemFilesText.kind(item.category), path: item.path, note: status?.text,
                noteColor: color(of: status?.tone ?? .quiet)
            )
            .opacity(isThere ? 1 : 0.6)
            // An unsure file is never part of the Finder step; this only lets the user look at it.
            if item.ownership == .unsure, isThere {
                IconActionButton(systemImage: "folder", help: SystemFilesText.showInFinder) { actions.onShowFile(item) }
            }
        }
    }

    private func color(of tone: SystemFilesText.Tone) -> Color {
        switch tone {
        case .quiet: return AppTheme.textSecondary
        case .warning: return AppTheme.warning
        case .live: return AppTheme.success
        }
    }

    private func stepLine(number: Int?, _ step: SystemFilesText.Step, in guide: SystemFilesGuide) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.sm)) {
            if let number {
                Text("\(number)")
                    .font(scale.font(12, weight: .semibold, design: .rounded))
                    .foregroundStyle(AppTheme.textSecondary)
                    .accessibilityLabel("Step \(number)")
            }
            text(step.text, AppTheme.textPrimary)
            Spacer(minLength: AppTheme.Spacing.sm)
            switch step.action {
            case .openUninstaller: guide.uninstaller.map(uninstallerButton)
            case .showInFinder:
                SecondaryActionButton(title: SystemFilesText.showInFinder, systemImage: "folder", action: actions.onShowInFinder)
                    .help(SystemFilesText.finderHelp)
            case nil: EmptyView()
            }
        }
    }

    private var loginItemsLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: scale.space(AppTheme.Spacing.sm)) {
            text(SystemFilesText.loginItems, AppTheme.textSecondary)
            Spacer(minLength: AppTheme.Spacing.sm)
            SecondaryActionButton(title: "Open", action: actions.onOpenLoginItems)
                .help("Opens Login Items & Extensions in System Settings")
                .accessibilityLabel("Open Login Items & Extensions")
        }
    }

    private func text(_ words: String, _ color: Color) -> some View {
        Text(words)
            .font(scale.rowMeta)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

#if DEBUG
struct SystemFilesSection_Previews: PreviewProvider {
    static var previews: some View {
        let actions = SystemFilesActions(onOpenUninstaller: {}, onShowInFinder: {}, onShowFile: { _ in }, onOpenLoginItems: {})
        return VStack(alignment: .leading, spacing: 24) {
            SystemFilesSection(appName: "Harbor VPN", mode: .review, guide: SnapshotFixtures.harborGuide(), actions: actions)
            SystemFilesSection(appName: "Harbor VPN", mode: .result, guide: SnapshotFixtures.harborGuide(), actions: actions)
        }
        .padding()
        .frame(width: 720)
    }
}
#endif
