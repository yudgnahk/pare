import SwiftUI

/// Tops of the bars at the bottom of the content area, so a shell notice can stay above them.
struct BottomBarKey: PreferenceKey {
    static let defaultValue: [Anchor<CGPoint>] = []

    static func reduce(value: inout [Anchor<CGPoint>], nextValue: () -> [Anchor<CGPoint>]) {
        value = value + nextValue()
    }
}

extension View {
    /// A bar with buttons at the bottom of a page or task; no shell notice covers it.
    func bottomBar() -> some View {
        anchorPreference(key: BottomBarKey.self, value: .top) { [$0] }
    }
}

enum BottomBarLayout {
    /// How far a notice has to rise to clear the highest bar.
    static func lift(barTops: [CGFloat], height: CGFloat) -> CGFloat {
        max(0, height - (barTops.min() ?? height))
    }
}
