import SwiftUI
import AppKit
import PareCore

// MARK: - ProjectScanPathsView

struct ProjectScanPathsView: View {
    @Environment(\.pareDisplayScale) private var scale
    @StateObject private var viewModel = ProjectScanPathsViewModel()

    var body: some View {
        PathListSheet(
            title: "Project Scan Paths",
            subtitle: "Folders Pare scans for build caches.",
            subtitleHelp: "Finds build output (.cache, .next, dist, target, …). node_modules and .venv are offered only for idle projects, as Review.",
            headerAlignment: .top,
            listVerticalPadding: 12,
            isEmpty: viewModel.paths.isEmpty,
            emptyState: EmptyStateView(
                icon: "folder.badge.questionmark",
                title: "No project paths yet",
                message: "Add your ~/Projects folder."
            ),
            onAdd: viewModel.addPath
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
                .frame(width: 18)

            Text(path)
                .font(scale.font(12, weight: .medium, design: .monospaced))
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)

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

// MARK: - ProjectScanPathsViewModel

@MainActor
private final class ProjectScanPathsViewModel: ObservableObject {
    @Published private(set) var paths: [String] = []

    private let store = ProjectScanPathStore.shared

    init() {
        paths = store.paths
    }

    func addPath() {
        guard let url = FolderPicker.pick(message: "Choose a project folder", prompt: "Add") else { return }
        store.add(url.path)
        paths = store.paths
    }

    func removePath(_ path: String) {
        store.remove(path)
        paths = store.paths
    }
}
