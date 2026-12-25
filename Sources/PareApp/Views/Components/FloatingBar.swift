import SwiftUI

extension View {
    /// Padding, material panel and shadow of a floating bottom bar.
    func floatingBar() -> some View {
        modifier(FloatingBarModifier())
    }
}

private struct FloatingBarModifier: ViewModifier {
    @Environment(\.pareDisplayScale) private var scale

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, scale.space(AppTheme.Spacing.lg))
            .padding(.vertical, scale.space(AppTheme.Spacing.md))
            .background(FloatingBarBackground())
            .shadow(color: AppTheme.Shadow.card.opacity(AppTheme.Elevation.floating.opacity), radius: AppTheme.Elevation.floating.radius, y: AppTheme.Elevation.floating.y)
    }
}

private struct FloatingBarBackground: View {
    @Environment(\.isSnapshotRendering) private var isSnapshotRendering

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.hero, style: .continuous)
        ZStack {
            if isSnapshotRendering {
                shape.fill(AppTheme.panel)
            } else {
                shape.fill(.regularMaterial)
                shape.fill(AppTheme.cardFill.opacity(0.55))
            }
            shape.strokeBorder(AppTheme.Hairline.strong, lineWidth: 1)
        }
    }
}
