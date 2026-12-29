import AppKit
import Foundation
import PareCore

/// What happened to the rows Pare hands over since the task opened.
struct UpdateHandoffState: Equatable {
    /// By row id: the one line said after its button was pressed.
    private(set) var said: [String: String] = [:]
    /// Rows whose bundle now holds the new version.
    private(set) var updated: Set<String> = []

    func saying(_ text: String, for id: String) -> UpdateHandoffState {
        var next = self
        next.said = said.merging([id: text]) { _, new in new }
        return next
    }

    func marking(updated ids: Set<String>) -> UpdateHandoffState {
        var next = self
        next.updated = updated.union(ids)
        return next
    }
}

/// How a hand-over reaches the system; injected, so tests open nothing and read no real bundle.
struct UpdateHandoffTools {
    /// Launches the bundle at this address; false when it did not open.
    var openApp: @MainActor (URL) async -> Bool
    /// Opens a store address; false when nothing took it.
    var openStore: @MainActor (URL) -> Bool
    var appExists: (String) -> Bool
    var version: (String) -> BundleVersion?

    static var live: UpdateHandoffTools {
        UpdateHandoffTools(
            openApp: { url in
                await withCheckedContinuation { continuation in
                    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { app, _ in
                        continuation.resume(returning: app != nil)
                    }
                }
            },
            openStore: { NSWorkspace.shared.open($0) },
            appExists: { path in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
            },
            version: BundleVersion.read(appPath:)
        )
    }
}

/// The words of the rows Pare hands over; pure, so each route can be tested.
enum UpdateHandoffText {
    struct Row: Identifiable, Equatable {
        let id: String
        let name: String
        let appPath: String?
        let installed: String
        let new: String
        /// Why Pare does not run this update.
        let reason: String
        /// Nil when there is nothing to open: the row only explains.
        let button: String?
        /// What the button did.
        let said: String?
        let isUpdated: Bool
    }

    static let title = "You finish these"
    static let stillToDo = "Still to do"
    static let homebrewTitle = "Homebrew upgrades"
    static let openStore = "Open App Store"
    static let updated = "Updated"
    static let storeNotOpened = "The App Store did not open."
    static let storeScheme = "macappstore"
    /// Used when the store gave no page for the app; Apple documents no such address, so the store may just open.
    static let storeUpdatesPage = "macappstore://showUpdatesPage"
    static let updatedSymbol = "checkmark.circle.fill"
    /// Every SF Symbol this type names; a test checks that each one exists.
    static let symbols = [updatedSymbol]

    static func open(_ name: String) -> String { "Open \(name)" }
    static func opened(_ name: String) -> String { "Opened \(name). Choose Check for Updates in its menu." }
    static func openedStore(for name: String) -> String { "Opened the App Store. Update \(name) there." }
    static func notOpened(_ name: String) -> String { "\(name) did not open." }
    static func missing(_ name: String) -> String { "Pare can't find \(name) any more." }

    /// The button says only what it does: it opens the store or the app, and updates nothing.
    static func button(for item: UpdatePlanItem) -> String? {
        switch item.route {
        case .homebrew: return nil
        case .appStore: return openStore
        case .ownUpdater(let refusal):
            // Pinned stays as it is, so there is nothing to send the user to.
            guard refusal.reason != .pinnedInHomebrew, item.app != nil else { return nil }
            return open(item.name)
        }
    }

    /// Only an address of the store itself is ever opened.
    static func storePage(_ page: URL?) -> URL? {
        if let page, page.scheme?.lowercased() == storeScheme { return page }
        return URL(string: storeUpdatesPage)
    }

    static func rows(_ items: [UpdatePlanItem], state: UpdateHandoffState) -> [Row] {
        items.filter { $0.route.package == nil }.map { item in
            let isUpdated = state.updated.contains(item.id)
            return Row(
                id: item.id, name: item.name, appPath: item.app?.path, installed: item.installedVersion, new: item.newVersion,
                reason: item.route.reason ?? "", button: isUpdated ? nil : button(for: item), said: state.said[item.id],
                isUpdated: isUpdated
            )
        }
    }
}
