import SwiftUI

/// A share of a common scale as a rounded bar on its track; the number beside it carries the value.
struct ShareBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 6

    var body: some View {
        ShareBarFill(fraction: fraction)
            .fill(color)
            .background(AppTheme.Fill.control, in: Capsule())
            .frame(height: height)
            .accessibilityHidden(true)
    }
}

/// A `Shape` without animatable data, so a new sample snaps.
struct ShareBarFill: Shape {
    /// Anything above zero stays visible.
    static let minWidth: CGFloat = 2

    let fraction: Double

    func path(in rect: CGRect) -> Path {
        let width = Self.width(of: fraction, in: rect.width)
        guard width > 0 else { return Path() }
        let bar = CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height)
        return Path(roundedRect: bar, cornerRadius: min(width, rect.height) / 2)
    }

    static func width(of fraction: Double, in total: CGFloat) -> CGFloat {
        guard fraction > 0, total > 0 else { return 0 }
        return min(max(CGFloat(fraction) * total, minWidth), total)
    }
}

#if DEBUG
struct ShareBar_Previews: PreviewProvider {
    static var previews: some View {
        VStack(spacing: 12) {
            ShareBar(fraction: 1, color: AppTheme.accent)
            ShareBar(fraction: 0.35, color: AppTheme.warmText)
            ShareBar(fraction: 0.001, color: AppTheme.textTertiary, height: 4)
            ShareBar(fraction: 0, color: AppTheme.accent)
        }
        .frame(width: 120)
        .padding(24)
        .background(AppTheme.base)
        .previewDisplayName("ShareBar")
    }
}
#endif
