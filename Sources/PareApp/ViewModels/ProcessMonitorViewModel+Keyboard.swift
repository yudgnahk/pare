import Foundation
import PareCore

extension ProcessMonitorViewModel {
    /// The list of a window got or lost the keyboard; meanwhile its rows keep their order.
    func setListFocused(_ isFocused: Bool, host: UUID) {
        guard isShown(in: host) else { return }
        setAiming(isFocused, at: .keyboard, host: host)
        let last = rowFocus[host] ?? ProcessRowFocus()
        let focus = ProcessRowFocus(row: last.row ?? screen.rows.first?.id, isActive: isFocused, isOnMacOSLine: last.isOnMacOSLine)
        setRowFocus(focus.settled(rows: screen.rows, hasMacOSLine: screen.macOSLine != nil), host: host)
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
        if let command = command(for: key, host: host) { perform(command, host: host) }
        return true
    }

    private func command(for key: ProcessListKey, host: UUID) -> ProcessListCommand? {
        if screen.focusedMacOSLines.contains(host) {
            return .onMacOSLine(key, rows: screen.rows, hasTicks: !selection.isEmpty)
        }
        return .make(
            key, rows: screen.rows, focused: screen.focusedRows[host], hasTicks: !selection.isEmpty,
            hasMacOSLine: screen.macOSLine != nil
        )
    }

    private func perform(_ command: ProcessListCommand, host: UUID) {
        switch command {
        case .focus(let id): setRowFocus(ProcessRowFocus(row: id, isActive: true), host: host)
        case .toggle(let id): toggle(id)
        case .tick(let id): toggleSelection(id)
        case .askAboutTicked: requestQuit()
        case .ask(let id): requestQuit(only: id)
        case .openInPaseo(let id): openInPaseo(id)
        case .focusMacOSLine:
            setRowFocus(ProcessRowFocus(row: rowFocus[host]?.row, isActive: true, isOnMacOSLine: true), host: host)
        case .toggleMacOS: toggleMacOS()
        }
    }
}
