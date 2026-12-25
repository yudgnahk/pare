import Foundation
import PareCore

extension ProcessMonitorViewModel {
    /// The list of a window got or lost the keyboard; meanwhile its rows keep their order.
    func setListFocused(_ isFocused: Bool, host: UUID) {
        guard isShown(in: host) else { return }
        setAiming(isFocused, at: .keyboard, host: host)
        let last = rowFocus[host]?.row
        setRowFocus(ProcessRowFocus(row: last ?? screen.rows.first?.id, isActive: isFocused), host: host)
    }

    /// Acts only on the row with the ring, through the same calls as the mouse. False leaves the key to the page.
    func press(_ key: ProcessListKey, host: UUID) -> Bool {
        guard rowFocus[host]?.isActive == true else { return false }
        if isAsking {
            if key == .escape || key == .returnKey { cancelQuestion() }
            return true
        }
        if key == .escape {
            guard inputs.isFiltered || !query.isEmpty || !selection.isEmpty else { return false }
            escape()
            return true
        }
        let command = ProcessListCommand.make(
            key, rows: screen.rows, focused: screen.focusedRows[host], hasTicks: !selection.isEmpty
        )
        if let command { perform(command, host: host) }
        return true
    }

    private func perform(_ command: ProcessListCommand, host: UUID) {
        switch command {
        case .focus(let id): setRowFocus(ProcessRowFocus(row: id, isActive: true), host: host)
        case .toggle(let id): toggle(id)
        case .tick(let id): toggleSelection(id)
        case .askAboutTicked: requestQuit()
        case .ask(let id): requestQuit(only: id)
        case .openInPaseo(let id): openInPaseo(id)
        }
    }
}
