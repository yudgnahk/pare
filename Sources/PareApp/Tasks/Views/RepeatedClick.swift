import AppKit

/// The second click of a double click: one answer, not two, on whatever a first click put under the pointer.
enum RepeatedClick {
    /// Keys and VoiceOver never are.
    static func isOne(_ event: NSEvent?) -> Bool {
        guard let event, isClick(event) else { return false }
        return event.clickCount > 1
    }

    static func isClick(_ event: NSEvent) -> Bool {
        event.type == .leftMouseUp || event.type == .leftMouseDown
    }

    /// Runs `action` unless the click that is being handled is a repeated one.
    @MainActor
    static func ignoring(_ action: () -> Void) {
        guard !isOne(NSApp?.currentEvent) else { return }
        action()
    }
}
