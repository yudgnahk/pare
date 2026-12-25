import AppKit
import SwiftUI

/// The page of an open question and the question itself, to tell a click on one from a click on the other.
@MainActor
final class OutsideClickArea {
    enum Place {
        case question, page, elsewhere
    }

    weak var page: NSView?
    weak var question: NSView?

    /// Window coordinates. Without a known question every click on the page is outside it.
    static func place(of point: NSPoint, page: NSRect, question: NSRect?) -> Place {
        if let question, question.contains(point) { return .question }
        return page.contains(point) ? .page : .elsewhere
    }

    func place(of point: NSPoint) -> Place {
        guard let page else { return .elsewhere }
        return Self.place(of: point, page: Self.frame(page), question: question.map(Self.frame))
    }

    private static func frame(_ view: NSView) -> NSRect {
        view.convert(view.bounds, to: nil)
    }
}

/// While active, a click outside the question runs `onClick`. On the page it does nothing else: no row ticks or opens under it.
struct OutsideClickReader: NSViewRepresentable {
    let area: OutsideClickArea
    let isActive: Bool
    let onClick: () -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.area = area
        area.page = view
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.onClick = onClick
        view.setActive(isActive)
    }

    static func dismantleNSView(_ view: ReaderView, coordinator: ()) {
        view.setActive(false)
    }

    final class ReaderView: NSView {
        weak var area: OutsideClickArea?
        var onClick: (() -> Void)?
        private var monitor: Any?

        func setActive(_ isActive: Bool) {
            if !isActive {
                monitor.map(NSEvent.removeMonitor)
                monitor = nil
            } else if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(
                    matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
                ) { [weak self] event in
                    guard let self else { return event }
                    return self.handle(event)
                }
            }
        }

        /// Nil swallows the click; one outside the page, such as another tab, still works.
        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window, let area else { return event }
            let place = area.place(of: event.locationInWindow)
            if place == .question { return event }
            // The double click that opened the question must not close it again.
            if place == .page, RepeatedClick.isOne(event) { return nil }
            onClick?()
            return place == .page ? nil : event
        }
    }
}

/// Marks the question; attach with `.background`.
struct OutsideClickQuestion: NSViewRepresentable {
    let area: OutsideClickArea

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        area.question = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
