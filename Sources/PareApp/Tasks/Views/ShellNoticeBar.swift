import AppKit
import SwiftUI

/// A notice at the bottom of the content area: what went wrong, one action, dismiss.
struct ShellNoticeBar: View {
    let notice: ShellNotice
    let onDismiss: () -> Void

    @Environment(\.pareDisplayScale) private var scale
    @State private var arming = ClickArming()

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.md, style: .continuous)
        HStack(alignment: notice.detail == nil ? .center : .top, spacing: scale.space(10)) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .font(scale.caption)
                .foregroundStyle(notice.isError ? AppTheme.warning : AppTheme.accent)
                .accessibilityHidden(true)
            textAndAction
            // A double click must not also close the error that comes back in its place.
            Button(action: { RepeatedClick.ignoring(onDismiss) }) {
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
        // The next step of a quit question puts another button under the pointer.
        .armsClicks(arming, for: notice.id)
    }

    @ViewBuilder
    private var textAndAction: some View {
        if let action = notice.action {
            let button = SecondaryActionButton(title: action.title) { arming.press(action.run) }.fixedSize()
            // Large text: the button moves under the words instead of squeezing them.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: scale.space(10)) {
                    texts.frame(minWidth: textWidth, idealWidth: textWidth, maxWidth: .infinity, alignment: .leading)
                    button
                }
                VStack(alignment: .leading, spacing: scale.space(AppTheme.Spacing.sm)) {
                    texts.frame(maxWidth: .infinity, alignment: .leading)
                    button
                }
            }
        } else {
            texts.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var textWidth: CGFloat { scale.space(280) }

    /// Never cut: an error is read here and nowhere else.
    private var texts: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(notice.text)
                .font(notice.detail == nil ? scale.caption : scale.caption.weight(.semibold))
                .foregroundStyle(AppTheme.textPrimary)
            if let detail = notice.detail {
                Text(detail)
                    .font(scale.caption)
                    .foregroundStyle(AppTheme.textSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Draws `TaskCenter.notice`, or a quit question without a task screen, above every bottom bar; nothing at all while there is none.
struct ShellNoticeHost: View {
    @ObservedObject var tasks: TaskCenter
    let bars: [Anchor<CGPoint>]

    var body: some View {
        let quitQuestion = tasks.quitQuestionWithoutScreen
        if let notice = quitQuestion?.notice ?? tasks.notice {
            GeometryReader { area in
                ShellNoticeBar(notice: notice, onDismiss: { quitQuestion.map { $0.answer(false) } ?? tasks.dismissNotice() })
                    .id(notice.id)
                    .background(GeometryReader { bar in
                        Color.clear.preference(key: ShellNoticeHeightKey.self, value: bar.size.height)
                    })
                    .padding(.horizontal, AppTheme.Spacing.pageHorizontal)
                    .padding(.bottom, AppTheme.Spacing.md + lift(in: area))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            .onAppear { announce(notice) }
            .onChange(of: notice) { announce($0) }
            // At launch there is no key window to speak from yet.
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in announce(notice) }
        }
    }

    private func lift(in area: GeometryProxy) -> CGFloat {
        BottomBarLayout.lift(barTops: bars.map { area[$0].y }, height: area.size.height)
    }

    private func announce(_ notice: ShellNotice) {
        tasks.announceOnce(notice, post: TaskAnnouncer.post)
    }
}
