import AppKit

/// Puts a window on screen for a quit question that would otherwise be asked where nobody sees it.
@MainActor
enum QuitWindow {
    struct State: Equatable {
        let isVisible: Bool
        let isMiniaturized: Bool
    }

    enum Choice: Equatable {
        case front(Int)
        case restore(Int)
        case openNew
    }

    /// A closed window can still be listed: it is neither visible nor in the Dock.
    nonisolated static func choice(among windows: [State]) -> Choice {
        if let index = windows.firstIndex(where: { $0.isVisible && !$0.isMiniaturized }) { return .front(index) }
        if let index = windows.firstIndex(where: \.isMiniaturized) { return .restore(index) }
        return .openNew
    }

    static func bringForward(openNew: @escaping () -> Void) {
        guard let app = NSApp else { return }
        app.activate(ignoringOtherApps: true)
        guard app.isHidden else { return showOne(of: app, openNew: openNew) }
        app.unhide(nil)
        // The windows of a hidden app are back one turn later.
        Task { @MainActor in showOne(of: app, openNew: openNew) }
    }

    private static func showOne(of app: NSApplication, openNew: () -> Void) {
        // Front to back, so the window used last wins.
        let windows = app.orderedWindows + app.windows.filter { !app.orderedWindows.contains($0) }
        let pages = windows.filter { $0.canBecomeMain && !($0 is NSPanel) }
        switch choice(among: pages.map { State(isVisible: $0.isVisible, isMiniaturized: $0.isMiniaturized) }) {
        case .front(let index): pages[index].makeKeyAndOrderFront(nil)
        case .restore(let index):
            pages[index].deminiaturize(nil)
            pages[index].makeKeyAndOrderFront(nil)
        case .openNew: openNew()
        }
    }
}
