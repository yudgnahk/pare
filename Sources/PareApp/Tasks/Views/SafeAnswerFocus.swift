import AppKit

/// Keyboard focus for a question's Cancel, without handing it to a text field.
@MainActor
enum SafeAnswerFocus {
    static func take(_ focus: () -> Void) {
        take(window: NSApp?.keyWindow, hasKeyboardNavigation: NSApp?.isFullKeyboardAccessEnabled == true, focus: focus)
    }

    static func take(window: NSWindow?, hasKeyboardNavigation: Bool, focus: () -> Void) {
        // A search field would keep Return and Esc for itself.
        window?.makeFirstResponder(nil)
        // Without Keyboard Navigation no button takes the focus, and SwiftUI would give it to a text field instead.
        if hasKeyboardNavigation { focus() }
    }
}
