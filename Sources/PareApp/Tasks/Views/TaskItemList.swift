import SwiftUI

/// The per-item list of Progress and Result.
struct TaskItemList: View {
    let items: [TaskItem]

    @Environment(\.pareDisplayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded: Set<String> = []

    var body: some View {
        let animation = items.count <= TaskScreenMetrics.animatedRowLimit
            ? MotionPolicy.animation(AppTheme.Motion.quick, reduceMotion: reduceMotion) : nil
        LazyVStack(spacing: scale.space(AppTheme.Spacing.sm)) {
            ForEach(items) { item in
                TaskItemRow(item: item, isExpanded: expanded.contains(item.id)) {
                    expanded = expanded.symmetricDifference([item.id])
                }
                .animation(animation, value: item.state)
            }
        }
    }
}
