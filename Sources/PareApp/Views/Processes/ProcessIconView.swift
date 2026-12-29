import SwiftUI

/// The app's icon, or a symbol on a quiet tile outside an app; a process of its parent's app leaves the place empty.
struct ProcessIconView: View {
    let source: ProcessIconSource
    let size: CGFloat
    var cache = AppIconCache.shared

    @State private var image: NSImage?

    var body: some View {
        Group {
            switch source {
            case .app(let path): appIcon(path)
            case .symbol(let name): tile(name)
            case .sameAppAsParent: Color.clear
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func appIcon(_ path: String) -> some View {
        Group {
            // A lookup only, so a row scrolled back into view shows its icon at once.
            if let icon = image ?? cache.cachedIcon(forPath: path) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
            } else {
                tile(OwnerIcon.unknownSymbol)
            }
        }
        .task(id: path) { image = cache.icon(forPath: path) }
    }

    private func tile(_ symbol: String) -> some View {
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(AppTheme.Fill.control)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
            }
    }
}
