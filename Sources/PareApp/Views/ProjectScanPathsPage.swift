import SwiftUI
import PareCore

struct ProjectScanPathsPage: View {
    static let title = "Project Scan Paths"
    private static let help = "Finds build output (.cache, .next, dist, target, …). node_modules and .venv are offered only for idle projects, as Review."

    /// Title of the destination Back returns to.
    let backTitle: String
    let onBack: () -> Void

    @Environment(\.pareDisplayScale) private var scale
    @StateObject private var viewModel: ProjectScanPathsViewModel

    init(store: ProjectScanPathStore, backTitle: String, onBack: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: ProjectScanPathsViewModel(store: store))
        self.backTitle = backTitle
        self.onBack = onBack
    }

    var body: some View {
        PathListPage(
            header: TaskHeaderModel(
                backTitle: backTitle, title: Self.title, facts: "Folders Pare scans for build caches.",
                announcement: Self.title, factsHelp: Self.help
            ),
            isEmpty: viewModel.paths.isEmpty,
            emptyState: EmptyStateView(
                icon: "folder.badge.questionmark",
                title: "No project paths yet",
                message: "Add your ~/Projects folder."
            ),
            onAdd: viewModel.addFolder,
            onBack: onBack
        ) {
            ForEach(viewModel.paths, id: \.self) { path in
                pathRow(path)
            }
        }
    }

    private func pathRow(_ path: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "folder.fill")
                .font(scale.font(14, weight: .medium))
                .foregroundStyle(AppTheme.accent)
                .frame(width: scale.space(18))

            Text(path)
                .font(scale.font(12, weight: .medium, design: .monospaced))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(path)

            Spacer()

            Button(role: .destructive) {
                viewModel.removePath(path)
            } label: {
                Image(systemName: "xmark")
                    .font(scale.font(11, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
            }
            .buttonStyle(.borderless)
            .help("Remove from scan paths")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(AppTheme.Fill.subtle, in: RoundedRectangle(cornerRadius: AppTheme.Radius.row, style: .continuous))
    }
}
