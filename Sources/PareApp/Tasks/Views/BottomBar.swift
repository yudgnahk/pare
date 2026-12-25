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

/// Height of the shell notice on screen; 0 without one.
struct ShellNoticeHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ShellNoticeRoomKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// What a scrolling page adds below its last row, so that row can rise above the notice.
    var shellNoticeRoom: CGFloat {
        get { self[ShellNoticeRoomKey.self] }
        set { self[ShellNoticeRoomKey.self] = newValue }
    }
}

private struct ShellNoticeRoom: ViewModifier {
    @Environment(\.shellNoticeRoom) private var room

    func body(content: Content) -> some View {
        content.padding(.bottom, room)
    }
}

extension View {
    /// For the content of a scroll view: no shell notice then covers its last buttons for good.
    func roomForShellNotice() -> some View {
        modifier(ShellNoticeRoom())
    }
}

enum BottomBarLayout {
    /// The notice and the gap under it.
    static func room(noticeHeight: CGFloat) -> CGFloat {
        noticeHeight > 0 ? noticeHeight + AppTheme.Spacing.md : 0
    }

    /// How far a notice has to rise to clear the highest bar.
    static func lift(barTops: [CGFloat], height: CGFloat) -> CGFloat {
        max(0, height - (barTops.min() ?? height))
    }
}
