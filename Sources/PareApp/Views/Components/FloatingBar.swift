import SwiftUI

extension View {
    /// Padding, material panel and shadow of a floating bottom bar.
    /// `tint` colours the border and washes the ground: a question that can lose something.
    func floatingBar(tint: Color? = nil) -> some View {
        modifier(FloatingBarModifier(tint: tint))
    }
}

private struct FloatingBarModifier: ViewModifier {
    let tint: Color?
    @Environment(\.pareDisplayScale) private var scale

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, scale.space(AppTheme.Spacing.lg))
            .padding(.vertical, scale.space(AppTheme.Spacing.md))
            .background(FloatingBarBackground(tint: tint))
            .shadow(color: AppTheme.Shadow.card.opacity(AppTheme.Elevation.floating.opacity), radius: AppTheme.Elevation.floating.radius, y: AppTheme.Elevation.floating.y)
    }
}

private struct FloatingBarBackground: View {
    let tint: Color?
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
            if let tint { shape.fill(tint.opacity(FloatingBarStyle.washOpacity)) }
            shape.strokeBorder(tint ?? AppTheme.Hairline.strong, lineWidth: 1)
        }
    }
}

enum FloatingBarStyle {
    static let washOpacity = 0.08
}
