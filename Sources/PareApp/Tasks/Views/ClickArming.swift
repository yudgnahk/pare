import AppKit
import SwiftUI

/// Holds back a mouse click on a button that has only just appeared, or that now means something else.
/// Keys and VoiceOver pass, and the button looks the same.
@MainActor
final class ClickArming {
    nonisolated static let delay: TimeInterval = 0.5

    /// On the clock of `NSEvent.timestamp`.
    private let now: () -> TimeInterval
    private var armedAt: TimeInterval = 0
    /// VoiceOver presses while the last click is still AppKit's current event; that click is not a new one.
    private var seenClick: TimeInterval?

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }

    func arm() { arm(NSApp?.currentEvent) }

    func arm(_ event: NSEvent?) {
        armedAt = now()
        see(event)
    }

    /// Runs `action` unless the click came too soon or repeats another; what it changed gets its own moment.
    func press(after delay: TimeInterval = ClickArming.delay, _ action: () -> Void) {
        guard accepts(NSApp?.currentEvent, after: delay) else { return }
        action()
        arm()
    }

    /// By the click's own time: one that waited in the queue was aimed at what stood there before.
    func accepts(_ event: NSEvent?, after delay: TimeInterval = ClickArming.delay) -> Bool {
        guard let event, RepeatedClick.isClick(event) else { return true }
        if event.timestamp == seenClick, now() - armedAt >= delay { return true }
        see(event)
        return !RepeatedClick.isOne(event) && event.timestamp - armedAt >= delay
    }

    private func see(_ event: NSEvent?) {
        guard let event, RepeatedClick.isClick(event) else { return }
        seenClick = event.timestamp
    }
}

extension View {
    /// Starts the moment again when the view appears and when `content`, what a click agrees to, changes.
    func armsClicks<Content: Equatable>(_ arming: ClickArming, for content: Content) -> some View {
        onAppear { arming.arm() }.onChange(of: content) { _ in arming.arm() }
    }

    func armsClicks(_ arming: ClickArming) -> some View {
        onAppear { arming.arm() }
    }
}
