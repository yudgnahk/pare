import SwiftUI
import PareCore

/// Bar under the app list while apps are ticked; Uninstall always opens the sheet first.
struct UninstallSelectionBar: View {
    @ObservedObject var viewModel: AppManagerViewModel

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        let apps = viewModel.selectedApps
        HStack(spacing: AppTheme.Spacing.md) {
            Text(Self.title(count: apps.count, bytes: apps.reduce(0) { $0 + $1.sizeBytes }))
                .font(scale.font(14, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
            Spacer(minLength: AppTheme.Spacing.sm)
            SecondaryActionButton(title: "Clear") { viewModel.clearAppSelection() }
            PrimaryActionButton(title: "Uninstall…", systemImage: "trash", style: .compact, tint: .review) {
                viewModel.requestUninstallSelected()
            }
        }
        .padding(.horizontal, scale.space(AppTheme.Spacing.lg))
        .padding(.vertical, scale.space(AppTheme.Spacing.md))
        .background(AppTheme.cardFill, in: RoundedRectangle(cornerRadius: AppTheme.Radius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.Radius.lg, style: .continuous)
                .strokeBorder(AppTheme.Hairline.strong, lineWidth: 1)
        )
    }

    static func title(count: Int, bytes: Int64) -> String {
        "\(count) selected · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
    }
}

#if DEBUG
struct UninstallSelectionBar_Previews: PreviewProvider {
    static var previews: some View {
        UninstallSelectionBar(viewModel: makeModel())
            .padding(24)
            .frame(width: 720)
            .background(AppTheme.base)
    }

    @MainActor
    private static func makeModel() -> AppManagerViewModel {
        let model = AppManagerViewModel()
        model.applySnapshotUninstall(apps: SnapshotFixtures.uninstallApps, selected: SnapshotFixtures.uninstallSelection)
        return model
    }
}
#endif
