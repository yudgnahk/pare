import AppKit
import SwiftUI

/// The list's one Tab stop. AppKit, because on macOS 13 `.focusable()` works only with Keyboard Navigation switched on.
struct ProcessListKeyReader: NSViewRepresentable {
    let hasRows: Bool
    let isAsking: Bool
    /// Read when the focus leaves, before this view hears of the question.
    let asksNow: () -> Bool
    /// `arrived` is false when only the window came to the front.
    let onFocus: (_ isFocused: Bool, _ arrived: Bool) -> Void
    /// False passes the key on.
    let onKey: (ProcessListKey) -> Bool

    func makeNSView(context: Context) -> KeyView { KeyView() }

    func updateNSView(_ view: KeyView, context: Context) {
        view.asksNow = asksNow
        view.onFocus = onFocus
        view.onKey = onKey
        view.isAvailable = hasRows && !isAsking
        if !isAsking { view.returnAfterQuestion() }
    }

    final class KeyView: NSView {
        var asksNow: (() -> Bool)?
        var onFocus: ((Bool, Bool) -> Void)?
        var onKey: ((ProcessListKey) -> Bool)?
        var isAvailable = false
        private static let tabKeyCode: UInt16 = 48
        private var wasFocused = false
        private var returnsAfterQuestion = false

        override var acceptsFirstResponder: Bool { isAvailable }
        /// Clicks belong to the rows; the ring moves by keys only.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func becomeFirstResponder() -> Bool {
            report(arrived: true)
            return super.becomeFirstResponder()
        }

        override func resignFirstResponder() -> Bool {
            returnsAfterQuestion = asksNow?() == true
            report()
            return super.resignFirstResponder()
        }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == Self.tabKeyCode { return leave(by: event) }
            guard let key = ProcessListKey(keyCode: event.keyCode, modifiers: event.modifierFlags) else {
                return super.keyDown(with: event)
            }
            if event.isARepeat, !key.repeats { return }
            if onKey?(key) != true { super.keyDown(with: event) }
        }

        /// SwiftUI does not handle Tab for an AppKit view: without this the focus would never leave the list.
        private func leave(by event: NSEvent) {
            switch event.modifierFlags.intersection(ProcessListKey.modifiers) {
            case []: window?.selectNextKeyView(self)
            case .shift: window?.selectPreviousKeyView(self)
            default: super.keyDown(with: event)
            }
        }

        /// The question took the focus from the list, so its answer gives it back.
        func returnAfterQuestion() {
            guard returnsAfterQuestion else { return }
            returnsAfterQuestion = false
            DispatchQueue.main.async { [self] in
                guard let window, isAvailable, !(window.firstResponder is NSText) else { return }
                window.makeFirstResponder(self)
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                center.removeObserver(self, name: name, object: nil)
                if let window { center.addObserver(self, selector: #selector(windowKeyChanged), name: name, object: window) }
            }
            report()
        }

        @objc private func windowKeyChanged() { report() }

        /// Later, because the focus can change inside a view update; `self` stays alive until the list was let go.
        private func report(arrived: Bool = false) {
            DispatchQueue.main.async { [self] in
                let isFocused = window.map { $0.isKeyWindow && $0.firstResponder === self } ?? false
                guard isFocused != wasFocused else { return }
                wasFocused = isFocused
                onFocus?(isFocused, arrived)
            }
        }
    }
}

extension ProcessListKey {
    static let modifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    /// Virtual key codes, the same on every keyboard layout.
    init?(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        let held = modifiers.intersection(Self.modifiers)
        switch (keyCode, held) {
        case (126, []): self = .up
        case (125, []): self = .down
        case (123, []): self = .left
        case (124, []): self = .right
        case (49, []): self = .space
        case (36, []), (76, []): self = .returnKey
        case (53, []): self = .escape
        case (51, .command): self = .commandDelete
        default: return nil
        }
    }
}
