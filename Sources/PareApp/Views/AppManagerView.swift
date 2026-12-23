import SwiftUI
import AppKit
import PareCore

struct AppManagerView: View {
    @ObservedObject var viewModel: AppManagerViewModel
    let homebrew: HomebrewManagerViewModel
    @Environment(\.pareDisplayScale) private var scale
    @FocusState private var isSearchFocused: Bool

    /// Token that changes when list membership / order inputs change so the
    /// scroll view can reset to a stable top origin instead of mid-list jumps.
    private var listResetToken: String {
        [
            viewModel.searchText,
            viewModel.showSystemApps ? "1" : "0",
            viewModel.showOnlyOutdated ? "1" : "0",
            viewModel.sortField.rawValue,
            viewModel.sortAscending ? "asc" : "desc",
            "\(viewModel.filteredApps.count)"
        ].joined(separator: "|")
    }

    var body: some View {
        ZStack {
            // Shell provides AppBackgroundView.

            // Fixed chrome (header / filters / metrics) + list region below.
            // Only the list scrolls — chrome never rides the scroll view.
            VStack(spacing: 0) {
                headerBar
                filterBar
                    .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                    .padding(.top, scale.space(AppTheme.Spacing.md))
                    .padding(.bottom, scale.space(AppTheme.Spacing.sm))
                metricsRow
                    .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                    .padding(.bottom, scale.space(AppTheme.Spacing.md))
                    // Reserve a constant strip so chips appearing/disappearing
                    // don't shove the list origin up/down.
                    .frame(minHeight: scale.space(34), alignment: .leading)

                appTable

                if !viewModel.selectedApps.isEmpty {
                    UninstallSelectionBar(viewModel: viewModel)
                        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                        .padding(.vertical, AppTheme.Spacing.md)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .motionAwareAnimation(AppTheme.Motion.standard, value: viewModel.selectedApps.isEmpty)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $viewModel.showUninstallSheet) {
            AppUninstallSheet(viewModel: viewModel)
        }
        .homebrewOperationSheets(homebrew) { viewModel.loadIfNeeded() }
        .onAppear {
            viewModel.loadIfNeeded()
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        PageHeader(
            destination: .apps,
            subtitle: nil
        ) {
            if viewModel.loadState == .loading {
                ProgressView()
                    .controlSize(.small)
                    .tint(AppTheme.accent)
                SecondaryActionButton(title: "Cancel") {
                    viewModel.cancelLoad()
                }
            } else {
                if viewModel.loadState == .loaded {
                    SecondaryActionButton(
                        title: viewModel.checkingUpdates ? "Checking…" : "Check Updates",
                        systemImage: "arrow.down.circle",
                        isLoading: viewModel.checkingUpdates,
                        role: .accent,
                        isEnabled: !viewModel.checkingUpdates
                    ) { viewModel.checkForUpdates() }
                }
                IconActionButton(systemImage: "arrow.clockwise", help: "Refresh") { viewModel.loadApps() }
            }
        }
    }

    // MARK: - Filter Bar
    // Single-row HStack (not FlowLayout) so toggles never reflow chrome height
    // and shift where the list starts.

    private var filterBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(AppTheme.textSecondary)
                    .font(scale.caption)
                TextField("Search apps…", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .focused($isSearchFocused)
                    .font(scale.body)
                    .foregroundStyle(AppTheme.textPrimary)
                if !viewModel.searchText.isEmpty {
                    Button { viewModel.searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.row, style: .continuous))
            .frame(maxWidth: 280)
            .background(FindShortcut(focus: $isSearchFocused))

            Toggle("Show system apps", isOn: $viewModel.showSystemApps)
                .toggleStyle(.checkbox)
                .font(scale.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .fixedSize()

            // Always reserve space so the filter row height/width stays stable
            // when updates become available after "Check Updates".
            Toggle(
                "Updates only\(viewModel.outdatedCount > 0 ? " (\(viewModel.outdatedCount))" : "")",
                isOn: $viewModel.showOnlyOutdated
            )
            .toggleStyle(.checkbox)
            .font(scale.caption)
            .foregroundStyle(viewModel.outdatedCount > 0 ? AppTheme.warning : AppTheme.textSecondary)
            .disabled(viewModel.outdatedCount == 0)
            .opacity(viewModel.outdatedCount > 0 ? 1 : 0.45)
            .fixedSize()

            Spacer(minLength: 8)

            sortMenu
        }
        .frame(maxWidth: .infinity, minHeight: scale.space(36), alignment: .leading)
    }

    private var sortMenu: some View {
        Menu {
            ForEach(AppManagerViewModel.SortField.allCases, id: \.self) { field in
                Button {
                    viewModel.toggleSort(field)
                } label: {
                    if viewModel.sortField == field {
                        Label(
                            "\(field.rawValue) \(viewModel.sortAscending ? "↑" : "↓")",
                            systemImage: viewModel.sortAscending ? "arrow.up" : "arrow.down"
                        )
                    } else {
                        Text(field.rawValue)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.arrow.down")
                Text("Sort: \(viewModel.sortField.rawValue)")
            }
            .font(scale.caption)
            .foregroundStyle(AppTheme.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.chip, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    // MARK: - Metrics Row

    private var metricsRow: some View {
        HStack(spacing: 12) {
            metricChip(
                label: "\(viewModel.listedApps.count)",
                sub: "apps",
                color: AppTheme.accent
            )
            metricChip(
                label: ByteCountFormatter.string(fromByteCount: viewModel.totalSizeBytes, countStyle: .file),
                sub: "total",
                color: AppTheme.textSecondary
            )
            if viewModel.checkingUpdates {
                metricChip(label: "Checking…", sub: "for updates", color: AppTheme.warning)
            } else if viewModel.outdatedCount > 0 {
                metricChip(
                    label: "\(viewModel.outdatedCount)",
                    sub: viewModel.outdatedCount == 1 ? "update available" : "updates available",
                    color: AppTheme.warning
                )
            }
            if let last = viewModel.lastUninstall {
                metricChip(
                    label: last.undoSaved
                        ? "\(last.trashedItems) trashed\(last.problems > 0 ? ", \(last.problems) failed" : "")"
                        : "Undo could not be fully saved",
                    sub: "last uninstall",
                    color: last.problems > 0 || !last.undoSaved ? AppTheme.review : AppTheme.success
                )
            }
            Spacer(minLength: 0)
        }
    }

    private func metricChip(label: String, sub: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(scale.chip)
                .foregroundStyle(color)
            Text(sub)
                .font(scale.chipSub)
                .foregroundStyle(AppTheme.textSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.row, style: .continuous))
    }

    // MARK: - App Table

    private var appTable: some View {
        VStack(spacing: 0) {
            if let feedback = viewModel.updateFeedback {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(AppTheme.accent)
                    Text(feedback)
                        .font(scale.body)
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Button {
                        viewModel.dismissUpdateFeedback()
                    } label: {
                        Image(systemName: "xmark")
                            .font(scale.font(11, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Dismiss")
                }
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                .padding(.vertical, 8)
            }

            Group {
                switch viewModel.loadState {
                case .idle:
                    emptyPrompt(icon: "apps.iphone", text: "Click Refresh to load installed apps")
                case .loading:
                    loadingPlaceholder
                case .error(let msg):
                    emptyPrompt(icon: "exclamationmark.triangle", text: msg)
                case .loaded:
                    if viewModel.filteredApps.isEmpty {
                        emptyPrompt(icon: emptyIcon, text: emptyMessage)
                    } else {
                        appList
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var emptyIcon: String {
        viewModel.showOnlyOutdated ? "checkmark.seal" : "magnifyingglass"
    }

    private var emptyMessage: String {
        if viewModel.showOnlyOutdated {
            if viewModel.checkingUpdates {
                return "Checking for updates…"
            }
            if !viewModel.hasCheckedUpdates {
                return "Click “Check Updates” to find outdated apps"
            }
            return "No updates found"
        }
        if !viewModel.searchText.isEmpty {
            return "No apps match the current search"
        }
        return "No apps match the current filters"
    }

    private var appList: some View {
        StableListContainer(resetToken: listResetToken) {
            tableHeader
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

    private var tableHeader: some View {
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

    private var loadingPlaceholder: some View {
        LoadingStateView(message: "Scanning installed applications…")
    }

    private func emptyPrompt(icon: String, text: String) -> some View {
        EmptyStateView(icon: icon, message: text)
    }
}

// MARK: - AppRow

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

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .none
        return f
    }()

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

            // Icon + name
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
                            .foregroundStyle(AppTheme.textSecondary.opacity(0.7))
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Version
            Text(app.version.isEmpty ? "—" : app.version)
                .font(scale.rowMono)
                .foregroundStyle(AppTheme.textSecondary)
                .frame(width: scale.colVersion, alignment: .leading)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(app.version)

            // Size
            Text(ByteCountFormatter.string(fromByteCount: app.sizeBytes, countStyle: .file))
                .font(scale.font(12, weight: .semibold, design: .rounded))
                .foregroundStyle(app.sizeBytes > 500_000_000 ? AppTheme.warmText : AppTheme.textPrimary)
                .frame(width: scale.colSize, alignment: .trailing)

            if scale.sizeClass != .compact {
                // Install date
                Text(app.installDate.map { Self.dateFormatter.string(from: $0) } ?? "—")
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: scale.colDate, alignment: .trailing)
            }

            // Always retain Last Used as a table column, even in compact windows.
            Text(app.lastUsed.map { Self.dateFormatter.string(from: $0) } ?? "—")
                .font(scale.rowMeta)
                .foregroundStyle(app.lastUsed == nil ? AppTheme.textSecondary.opacity(0.5) : AppTheme.textSecondary)
                .frame(width: scale.colDate, alignment: .trailing)
                .help(app.lastUsed == nil ? "macOS has no date for this app" : "")

            // Actions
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
                        .foregroundStyle(app.isSystemApp ? AppTheme.textSecondary.opacity(0.3) : AppTheme.review)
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
