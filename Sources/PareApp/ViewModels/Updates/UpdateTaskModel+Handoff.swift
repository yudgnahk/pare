import Foundation
import PareCore

// MARK: - Rows the user finishes

extension UpdateTaskModel {
    /// The rows Pare hands over, in every phase of the task.
    var handoffItems: [UpdatePlanItem] {
        if let review { return review.plan.handoffItems }
        return run == nil ? [] : confirmed?.plan.handoffItems ?? []
    }

    var handoffRows: [UpdateHandoffText.Row] { UpdateHandoffText.rows(handoffItems, state: handoff) }

    /// Opens the store or the app and says so; it presses nothing there and changes no setting.
    func openHandoff(_ id: String) {
        guard let item = handoffItems.first(where: { $0.id == id }), UpdateHandoffText.button(for: item) != nil else { return }
        switch item.route {
        case .homebrew:
            return
        case .appStore(let page):
            guard let url = UpdateHandoffText.storePage(page) else { return }
            say(tools.openStore(url) ? UpdateHandoffText.openedStore(for: item.name) : UpdateHandoffText.storeNotOpened, for: id)
        case .ownUpdater:
            item.app.map { openApp(at: $0.path, named: item.name, for: id) }
        }
    }

    /// Only the bundle at the listed path, and only while it is there; never an app found by name.
    private func openApp(at path: String, named name: String, for id: String) {
        guard tools.appExists(path) else { return say(UpdateHandoffText.missing(name), for: id) }
        Task {
            let opened = await tools.openApp(URL(fileURLWithPath: path))
            say(opened ? UpdateHandoffText.opened(name) : UpdateHandoffText.notOpened(name), for: id)
        }
    }

    private func say(_ text: String, for id: String) {
        // The task may have closed while the app was opening.
        guard handoffItems.contains(where: { $0.id == id }) else { return }
        handoff = handoff.saying(text, for: id)
    }

    /// Reads the bundles of the rows still open, when Pare is active again: the user may have updated one meanwhile.
    func recheckHandoffs() {
        let finished = handoffItems.filter { item in
            guard !handoff.updated.contains(item.id), let path = item.app?.path else { return false }
            return tools.version(path).map(item.isUpdated(to:)) ?? false
        }
        guard !finished.isEmpty else { return }
        handoff = handoff.marking(updated: Set(finished.map(\.id)))
    }
}
