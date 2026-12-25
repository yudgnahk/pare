import SwiftUI

#if DEBUG
import AppKit

/// Keeps a snapshot run off the desktop: no Dock icon, no activation, and the app's own window never on screen.
extension SnapshotRenderer {
    static let sceneWindowIdentifier = NSUserInterfaceItemIdentifier("pare.snapshot.scene")
    private static let windowWatcher = AppWindowWatcher()

    static var isRequested: Bool { ProcessInfo.processInfo.environment[environmentKey] != nil }

    /// Call before launch finishes, so the Dock never shows the app.
    static func goHeadlessIfRequested() {
        guard isRequested else { return }
        NSApp.setActivationPolicy(.accessory)
        // SwiftUI opens the WindowGroup window after launch; it would sit half drawn while scenes render.
        for name in [NSWindow.didUpdateNotification, NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification] {
            NotificationCenter.default.addObserver(
                windowWatcher, selector: #selector(AppWindowWatcher.windowChanged(_:)), name: name, object: nil
            )
        }
    }

    static func hideAppWindows() {
        NSApp.windows.forEach(hideIfAppWindow)
    }

    fileprivate static func hideIfAppWindow(_ window: NSWindow?) {
        guard let window, window.identifier != sceneWindowIdentifier, window.isVisible else { return }
        window.orderOut(nil)
    }
}

@MainActor
private final class AppWindowWatcher: NSObject {
    @objc func windowChanged(_ note: Notification) {
        SnapshotRenderer.hideIfAppWindow(note.object as? NSWindow)
    }
}
#endif
