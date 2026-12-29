import SwiftUI
import PareCore

struct AppManagerView: View {
    @ObservedObject var viewModel: AppManagerViewModel
    let homebrew: HomebrewManagerViewModel
    @Environment(\.pareDisplayScale) private var scale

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

            // Fixed chrome (header / filters / metrics) + list region below.
            // Only the list scrolls — chrome never rides the scroll view.
            VStack(spacing: 0) {
                headerBar
                filterBar
                    .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                    .padding(.top, scale.space(AppTheme.Spacing.md))
                    .padding(.bottom, scale.space(AppTheme.Spacing.sm))
                AppManagerMetricsRow(viewModel: viewModel)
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
    // An `HStack`, not `FlowLayout`: reflowing toggles would move where the list starts.

    private var filterBar: some View {
        HStack(spacing: 12) {
            SearchField(placeholder: "Search apps…", text: $viewModel.searchText)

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

            // Always there, for the same reason; it opens a Review and runs nothing by itself.
            SecondaryActionButton(
                title: "Update All", systemImage: "arrow.up.circle", isLoading: viewModel.isAskingForAllUpdates,
                isEnabled: viewModel.outdatedCount > 0 && viewModel.updatingAppIDs.isEmpty
            ) { viewModel.updateAll() }
            .help("Review the updates of every app that has one")
            .fixedSize()

            Spacer(minLength: 8)

            SortMenu(selected: viewModel.sortField, isAscending: viewModel.sortAscending) { viewModel.toggleSort($0) }
        }
        .frame(maxWidth: .infinity, minHeight: scale.space(36), alignment: .leading)
    }

    // MARK: - App Table

    private var appTable: some View {
        VStack(spacing: 0) {
            if let feedback = viewModel.updateFeedback {
                feedbackBanner(feedback)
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
                        AppManagerList(viewModel: viewModel, resetToken: listResetToken)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func feedbackBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(AppTheme.accent)
            Text(message)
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

    private var loadingPlaceholder: some View {
        LoadingStateView(message: "Scanning installed applications…")
    }

    private func emptyPrompt(icon: String, text: String) -> some View {
        EmptyStateView(icon: icon, message: text)
    }
}
