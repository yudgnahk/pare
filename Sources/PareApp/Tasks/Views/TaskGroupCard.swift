import SwiftUI

/// A titled group of a Review: count, size, an optional tick, paths on demand.
struct TaskGroupCard<Content: View>: View {
    let title: String
    /// One line: what happens to the group.
    var detail: String? = nil
    var count: Int? = nil
    var sizeText: String? = nil
    /// Nil when the group is not the user's choice.
    var isTicked: Binding<Bool>? = nil
    var paths: [TaskItemLine] = []
    @ViewBuilder var content: () -> Content

    @Environment(\.pareDisplayScale) private var scale
    @State private var showsPaths = false

    var body: some View {
        VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
            HStack(spacing: scale.space(AppTheme.Spacing.sm)) {
                if let isTicked {
                    Toggle("", isOn: isTicked)
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .accessibilityLabel(title)
                }
                Text(title)
                    .font(scale.rowTitle)
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(1)
                if let count {
                    Text(count == 1 ? "1 item" : "\(count) items")
                        .font(scale.rowMeta)
                        .foregroundStyle(AppTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: AppTheme.Spacing.sm)
                if let sizeText {
                    Text(sizeText)
                        .font(scale.font(12, weight: .semibold, design: .rounded))
                        .foregroundStyle(AppTheme.textPrimary)
                        .lineLimit(1)
                }
            }
            if let detail {
                Text(detail)
                    .font(scale.rowMeta)
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content()
            if !paths.isEmpty { pathList }
        }
        .padding(scale.space(AppTheme.Spacing.cardCompact))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.cardFill, in: RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous)
                .strokeBorder(AppTheme.Hairline.standard, lineWidth: 1)
        )
    }

    @ViewBuilder
    private var pathList: some View {
        Button(showsPaths ? "Hide paths" : "Show paths") { showsPaths.toggle() }
            .buttonStyle(.plain)
            .font(scale.rowMeta)
            .foregroundStyle(AppTheme.accentText)
            .accessibilityLabel(showsPaths ? "Hide paths of \(title)" : "Show paths of \(title)")
        if showsPaths {
            ForEach(paths) { TaskItemLineView(line: $0) }
        }
    }
}

extension TaskGroupCard where Content == EmptyView {
    init(
        title: String, detail: String? = nil, count: Int? = nil, sizeText: String? = nil,
        isTicked: Binding<Bool>? = nil, paths: [TaskItemLine] = []
    ) {
        self.init(
            title: title, detail: detail, count: count, sizeText: sizeText, isTicked: isTicked, paths: paths
        ) { EmptyView() }
    }
}
