import SwiftUI
import PareCore

struct HomebrewManagerView: View {
    @ObservedObject var viewModel: HomebrewManagerViewModel
    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.runningTaskLabel) private var runningTask

    /// Resets list scroll when search, tab, or dependency toggle changes.
    private var listResetToken: String {
        [
            viewModel.selectedTab.rawValue,
            viewModel.searchText,
            viewModel.showAllFormulae ? "1" : "0",
            "\(viewModel.filteredFormulae.count)",
            "\(viewModel.filteredCasks.count)",
            "\(viewModel.filteredOutdated.count)",
            "\(viewModel.filteredMigrationCandidates.count)"
        ].joined(separator: "|")
    }

    var body: some View {
        ZStack {

            if !viewModel.isInstalled {
                notInstalledPlaceholder
            } else {
                // Fixed chrome + scrollable list region only.
                VStack(spacing: 0) {
                    headerBar
                    if let reloadError = viewModel.reloadError {
                        reloadErrorBanner(reloadError)
                    }
                    HomebrewTabPicker(viewModel: viewModel)
                        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                        .padding(.top, scale.space(AppTheme.Spacing.md))
                        .padding(.bottom, 6)
                    filterBar
                        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                        .padding(.bottom, scale.space(AppTheme.Spacing.sm))
                        .frame(minHeight: scale.space(36), alignment: .leading)
                    // Homebrew's lock would make any other command wait for the update.
                    tabContent
                        .disabled(viewModel.isUpdatingList)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .homebrewOperationSheets(viewModel)
        .sheet(item: $viewModel.leaveConfirmCask) { cask in
            LeaveHomebrewConfirmSheet(
                cask: cask,
                quitsApp: $viewModel.leaveQuitsApp,
                busyLabel: runningTask,
                onCancel: { viewModel.cancelLeaveHomebrew() },
                onConfirm: { viewModel.confirmLeaveHomebrew() }
            )
        }
        .sheet(isPresented: $viewModel.showCleanupSheet) {
            HomebrewCleanupSheet(model: viewModel.makeCleanupModel(), busyLabel: runningTask) {
                viewModel.showCleanupSheet = false
                viewModel.load()
            }
        }
        .onAppear {
            viewModel.loadIfNeeded()
        }
    }

    private func reloadErrorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppTheme.warning)
            Text(message)
                .font(scale.caption)
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(2)
            Spacer()
            Button {
                viewModel.reloadError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
        .padding(.vertical, 6)
        .background(AppTheme.warning.opacity(0.12))
    }

    // MARK: - Header

    private var headerBar: some View {
        PageHeader(
            destination: .homebrew,
            subtitle: viewModel.isUpdatingList
                ? viewModel.updateProgress ?? "Asking Homebrew for its newest list…"
                : viewModel.listDateText
        ) {
            headerActions
        }
    }

    @ViewBuilder
    private var headerActions: some View {
        if viewModel.loadState == .loading {
            ProgressView()
                .controlSize(.small)
                .tint(AppTheme.accent)
                .frame(height: AppTheme.Control.secondaryHeight)
        } else if viewModel.isUpdatingList {
            ProgressView()
                .controlSize(.small)
                .tint(AppTheme.accent)
            SecondaryActionButton(title: "Stop") { viewModel.stopRefresh() }
        } else {
            if viewModel.loadState == .loaded && !viewModel.upgradeAllPackages.isEmpty {
                PrimaryActionButton(
                    title: "Upgrade All (\(viewModel.upgradeAllPackages.count))",
                    systemImage: "arrow.up.circle",
                    style: .compact
                ) { viewModel.requestUpgradeAll() }
            }
            if viewModel.loadState == .loaded {
                SecondaryActionButton(title: "Old Versions & Downloads", systemImage: "archivebox") {
                    viewModel.showCleanupSheet = true
                }
                .help("Preview what brew cleanup would remove")
            }
            IconActionButton(systemImage: "arrow.clockwise", help: "Update Homebrew's list and reload") { viewModel.refresh() }
        }
    }

    // MARK: - Filter bar (search + contextual toggle only)

    private var filterBar: some View {
        HStack(spacing: 12) {
            SearchField(placeholder: "Search…", text: $viewModel.searchText)

            Spacer(minLength: 8)

            // Always present so chrome height doesn't jump when leaving Formulae.
            Toggle("Show dependencies", isOn: $viewModel.showAllFormulae)
                .toggleStyle(.checkbox)
                .font(scale.caption)
                .foregroundStyle(AppTheme.textSecondary)
                .opacity(viewModel.selectedTab == .formulae ? 1 : 0)
                .disabled(viewModel.selectedTab != .formulae)
                .fixedSize()
                .onChange(of: viewModel.showAllFormulae) { _ in
                    if viewModel.selectedTab == .formulae {
                        viewModel.reloadFormulae()
                    }
                }

            if viewModel.selectedTab == .formulae {
                SortMenu(selected: viewModel.formulaSortField, isAscending: viewModel.formulaSortAscending) {
                    viewModel.toggleFormulaSort($0)
                }
                .help("Sort formulae by name, size, or install date")
            }
        }
    }

    // MARK: - Tab content

    @ViewBuilder
    private var tabContent: some View {
        switch viewModel.loadState {
        case .idle:
            emptyPrompt(icon: "shippingbox", text: "Click Refresh to load Homebrew packages")
        case .loading:
            loadingView
        case .error(let msg):
            emptyPrompt(icon: "exclamationmark.triangle", text: msg)
        case .loaded:
            VStack(spacing: 0) {
                switch viewModel.selectedTab {
                case .formulae: HomebrewFormulaeList(viewModel: viewModel, resetToken: listResetToken)
                case .casks: HomebrewCasksList(viewModel: viewModel, resetToken: listResetToken)
                case .outdated: HomebrewOutdatedList(viewModel: viewModel, resetToken: listResetToken)
                case .migrate: HomebrewMigrateList(viewModel: viewModel, resetToken: listResetToken)
                }
                if viewModel.selectedCount > 0 {
                    HomebrewBulkActionBar(viewModel: viewModel)
                }
            }
        }
    }

    // MARK: - Shared helpers

    private var loadingView: some View {
        LoadingStateView(message: "Loading Homebrew packages…")
    }

    private func emptyPrompt(icon: String, text: String) -> some View {
        EmptyStateView(icon: icon, message: text)
    }

    private var notInstalledPlaceholder: some View {
        VStack(spacing: 20) {
            Image(systemName: "shippingbox.fill")
                .font(scale.font(64))
                .foregroundStyle(AppTheme.textTertiary)
            Text("Homebrew isn't installed.")
                .font(scale.font(22, weight: .bold, design: .rounded))
                .foregroundStyle(AppTheme.textPrimary)
            Button("Visit brew.sh") {
                NSWorkspace.shared.open(URL(string: "https://brew.sh")!)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
