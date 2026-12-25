import SwiftUI

/// One line pinned to the bottom of the content area: what went wrong, one action, dismiss.
struct ShellNoticeBar: View {
    let notice: ShellNotice
    let onDismiss: () -> Void

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous)
        HStack(spacing: scale.space(10)) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .foregroundStyle(notice.isError ? AppTheme.warning : AppTheme.accent)
                .accessibilityHidden(true)
            Text(notice.text)
                .font(scale.caption)
                .foregroundStyle(AppTheme.textPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .help(notice.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action = notice.action {
                SecondaryActionButton(title: action.title, action: action.run).fixedSize()
            }
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(scale.font(11, weight: .semibold))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, scale.space(AppTheme.Spacing.cardCompact))
        .padding(.vertical, scale.space(10))
        .background(AppTheme.panel, in: shape)
        .overlay(shape.strokeBorder(AppTheme.Hairline.strong, lineWidth: 1))
        .shadow(color: AppTheme.Shadow.card, radius: AppTheme.Elevation.raised.radius, y: AppTheme.Elevation.raised.y)
        .frame(maxWidth: TaskScreenMetrics.contentMaxWidth)
        .onAppear { TaskAnnouncer.post(notice.text) }
    }
}

/// Draws `TaskCenter.notice`; nothing at all while there is none.
struct ShellNoticeHost: View {
    @ObservedObject var tasks: TaskCenter

    var body: some View {
        if let notice = tasks.notice {
            ShellNoticeBar(notice: notice, onDismiss: tasks.dismissNotice)
                .id(notice.id)
                .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                .padding(.bottom, AppTheme.Spacing.md)
        }
    }
}
