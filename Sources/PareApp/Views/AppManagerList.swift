import SwiftUI
import AppKit
import PareCore

/// The Apps table: one row per installed app.
struct AppManagerList: View {
    @ObservedObject var viewModel: AppManagerViewModel
    let resetToken: String
    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        StableListContainer(resetToken: resetToken) {
            header
        } content: {
            ForEach(viewModel.filteredApps) { app in
                AppRow(
                    app: app,
                    isUpdating: viewModel.updatingAppIDs.contains(app.id),
                    isSelected: Binding(
                        get: { viewModel.selectedAppIDs.contains(app.id) },
                        set: { viewModel.setApp(app, selected: $0) }
                    ),
                    onUpdate: { viewModel.updateApp(app) },
                    onUninstall: { viewModel.requestUninstall(for: app) }
                )
            }
        }
    }

    private var header: some View {
        TableHeaderRow(spacing: 0) {
            Spacer().frame(width: scale.scaled(AppRow.checkboxWidth))
            Text("Application")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("Version")
                .frame(width: scale.colVersion, alignment: .leading)
            Text("Size")
                .frame(width: scale.colSize, alignment: .trailing)
            if scale.sizeClass != .compact {
                Text("Installed")
                    .frame(width: scale.colDate, alignment: .trailing)
            }
            Text("Last Used")
                .frame(width: scale.colDate, alignment: .trailing)
            Spacer().frame(width: scale.scaled(AppRow.actionsWidth))
        }
    }
}

private struct AppRow: View {
    static let checkboxWidth: CGFloat = 28
    static let actionsWidth: CGFloat = 140

    let app: InstalledApp
    var isUpdating: Bool = false
    @Binding var isSelected: Bool
    var onUpdate: (() -> Void)? = nil
    let onUninstall: () -> Void
    @Environment(\.pareDisplayScale) private var scale
    @State private var isHovered = false

    private var hasUpdate: Bool { app.updateInfo?.hasUpdate == true }

    var body: some View {
        HStack(spacing: 0) {
            Toggle("", isOn: $isSelected)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(app.isSystemApp)
                .help(app.isSystemApp ? "System app (protected)" : "")
                .accessibilityLabel("Select \(app.name)")
                .frame(width: scale.scaled(Self.checkboxWidth), alignment: .leading)

            HStack(spacing: 10) {
                appIcon
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(app.name)
                            .font(scale.rowTitle)
                            .foregroundStyle(AppTheme.textPrimary)
                            .lineLimit(1)
                        if app.isSystemApp {
                            Badge(text: "SIP", color: AppTheme.textSecondary)
                        }
                        if app.isMAS {
                            Badge(text: "MAS", color: AppTheme.accent)
                        }
                        if app.isHomebrewManaged {
                            Badge(text: "brew", color: AppTheme.success)
                        }
                        if hasUpdate, let available = app.updateInfo?.displayVersion {
                            Badge(text: "→ \(available)", color: AppTheme.warning)
                        }
                    }
                    if let bundleID = app.bundleID {
                        Text(bundleID)
                            .font(scale.font(10, weight: .regular, design: .monospaced))
                            .foregroundStyle(AppTheme.textTertiary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(app.version.isEmpty ? "—" : app.version)
                .font(scale.rowMono)
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: scale.colVersion, alignment: .leading)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(app.version)

            Text(ScanReportPresenter.formatExactBytes(app.sizeBytes))
                .font(scale.font(12, weight: .semibold, design: .rounded))
                .foregroundStyle(app.sizeBytes > 500_000_000 ? AppTheme.warmText : AppTheme.textPrimary)
                .frame(width: scale.colSize, alignment: .trailing)

            if scale.sizeClass != .compact {
                Text(AppDateFormat.shortDay(app.installDate))
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: scale.colDate, alignment: .trailing)
            }

            // Always retain Last Used as a table column, even in compact windows.
            Text(AppDateFormat.shortDay(app.lastUsed))
                .font(scale.rowMeta)
                .foregroundStyle(app.lastUsed == nil ? AppTheme.textTertiary : AppTheme.textSecondary)
                .frame(width: scale.colDate, alignment: .trailing)
                .help(app.lastUsed == nil ? "macOS has no date for this app" : "")

            HStack(spacing: 8) {
                if hasUpdate {
                    updateButton
                }

                Button {
                    NSWorkspace.shared.selectFile(app.path, inFileViewerRootedAtPath: "")
                } label: {
                    Image(systemName: "folder")
                        .foregroundStyle(AppTheme.textSecondary)
                }
                .buttonStyle(.borderless)
                .help("Show in Finder")
                .accessibilityLabel("Show \(app.name) in Finder")

                Button(action: onUninstall) {
                    Image(systemName: "trash")
                        .foregroundStyle(app.isSystemApp ? AppTheme.textTertiary : AppTheme.review)
                }
                .buttonStyle(.borderless)
                .disabled(app.isSystemApp)
                .help(app.isSystemApp ? "System app (protected)" : "Uninstall \(app.name)")
                .accessibilityLabel(app.isSystemApp ? "Uninstall \(app.name), protected system app" : "Uninstall \(app.name)")
            }
            .frame(width: scale.scaled(AppRow.actionsWidth), alignment: .trailing)
            .opacity(isHovered || hasUpdate ? 1 : 0.6)
        }
        .hoverableRow(isHovered: $isHovered, verticalPadding: scale.space(10))
        .contextMenu {
            if hasUpdate {
                Button("Update…") { onUpdate?() }
            }
            Button("Open") {
                NSWorkspace.shared.openApplication(
                    at: URL(fileURLWithPath: app.path),
                    configuration: NSWorkspace.OpenConfiguration()
                )
            }
            Button("Show in Finder") {
                NSWorkspace.shared.selectFile(app.path, inFileViewerRootedAtPath: "")
            }
            Divider()
            Button("Uninstall…", role: .destructive) { onUninstall() }
                .disabled(app.isSystemApp)
        }
    }

    @ViewBuilder
    private var updateButton: some View {
        Button {
            onUpdate?()
        } label: {
            HStack(spacing: 4) {
                if isUpdating {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                } else {
                    Image(systemName: app.isHomebrewManaged ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                }
                Text(isUpdating ? "Checking" : "Update")
                    .font(scale.micro)
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(AppTheme.warning)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(AppTheme.warning.opacity(0.16))
            )
        }
        .buttonStyle(.borderless)
        .disabled(isUpdating || onUpdate == nil)
        .help(updateHelpText)
    }

    private var updateHelpText: String {
        guard let info = app.updateInfo else { return "Update" }
        if app.isHomebrewManaged {
            return "Update \(app.name) with Homebrew"
        }
        switch info.channel {
        case .mas:
            return "Open Mac App Store to update \(app.name) (\(info.displayVersion))"
        case .sparkle:
            return "Download update for \(app.name) (\(info.displayVersion))"
        }
    }

    private var appIcon: some View {
        Group {
            let icon = NSWorkspace.shared.icon(forFile: app.path)
            let side = scale.scaled(32)
            Image(nsImage: icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.chipCompact, style: .continuous))
        }
    }
}
