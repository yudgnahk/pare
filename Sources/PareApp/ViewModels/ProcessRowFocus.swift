import Foundation
import PareCore

/// The row the keyboard is on in one window: a process, never a position.
struct ProcessRowFocus: Equatable {
    /// Remembered while the focus is elsewhere, so coming back finds the same process.
    var row: ProcessID?
    /// The list has the keyboard, so the row shows its ring and takes keys.
    var isActive = false
    /// On the line under the rows instead; `row` is kept for later.
    var isOnMacOSLine = false

    /// The row after the list changed: the same process, else the closed branch that hides it, else the nearest row left.
    func following(
        from old: [ProcessRowModel], to new: [ProcessRowModel], isRunning: (ProcessID) -> Bool
    ) -> ProcessRowFocus {
        guard let first = new.first, isActive || row != nil else { return self }
        let shown = Set(new.map(\.id))
        if let row, shown.contains(row) { return self }
        var next = self
        next.row = first.id
        guard let row, let index = old.firstIndex(where: { $0.id == row }) else { return next }
        if isRunning(row), let branch = Self.ancestors(of: index, in: old).first(where: shown.contains) {
            next.row = branch
        } else if let nearest = Self.neighbours(of: index, in: old).first(where: shown.contains) {
            next.row = nearest
        }
        return next
    }

    /// Off a macOS line that is gone, to the row above it; onto it when no row is left.
    func settled(rows: [ProcessRowModel], hasMacOSLine: Bool) -> ProcessRowFocus {
        var next = self
        if !hasMacOSLine, isOnMacOSLine {
            next.isOnMacOSLine = false
            next.row = rows.last?.id ?? row
        } else if hasMacOSLine, rows.isEmpty {
            next.isOnMacOSLine = true
        }
        return next
    }

    /// Parent first.
    static func ancestors(of index: Int, in rows: [ProcessRowModel]) -> [ProcessID] {
        var depth = rows[index].depth
        return rows[..<index].reversed().compactMap { row in
            guard row.depth < depth else { return nil }
            depth = row.depth
            return row.id
        }
    }

    /// Below first, then above. Its own children come last: without their parent they turn up somewhere else.
    private static func neighbours(of index: Int, in rows: [ProcessRowModel]) -> [ProcessID] {
        let after = rows[(index + 1)...]
        let below = after.drop { $0.depth > rows[index].depth }
        let children = after.prefix(after.count - below.count)
        return (Array(below) + rows[..<index].reversed() + children).map(\.id)
    }
}

/// A key the list handles while it has the keyboard.
enum ProcessListKey: Equatable {
    case up, down, left, right, space, commandDelete, returnKey, escape

    /// Holding any other key down must not repeat what it did.
    var repeats: Bool { self == .up || self == .down }
}

/// What a key does, and to which process.
enum ProcessListCommand: Equatable {
    case focus(ProcessID)
    /// Opens or closes a branch.
    case toggle(ProcessID)
    case tick(ProcessID)
    case askAboutTicked
    case ask(ProcessID)
    case openInPaseo(ProcessID)
    case focusMacOSLine
    /// Shows or hides macOS's processes.
    case toggleMacOS

    /// On the macOS line, which stands below the last row.
    static func onMacOSLine(_ key: ProcessListKey, rows: [ProcessRowModel], hasTicks: Bool) -> ProcessListCommand? {
        switch key {
        case .up: return rows.last.map { .focus($0.id) }
        case .space, .returnKey: return .toggleMacOS
        case .commandDelete: return hasTicks ? .askAboutTicked : nil
        case .down, .left, .right, .escape: return nil
        }
    }

    /// Nil: the key does nothing here.
    static func make(
        _ key: ProcessListKey, rows: [ProcessRowModel], focused: ProcessID?, hasTicks: Bool, hasMacOSLine: Bool = false
    ) -> ProcessListCommand? {
        if key == .commandDelete, hasTicks { return .askAboutTicked }
        guard let index = rows.firstIndex(where: { $0.id == focused }) else { return nil }
        let row = rows[index]
        switch key {
        case .up: return index > 0 ? .focus(rows[index - 1].id) : nil
        case .down:
            if index + 1 < rows.count { return .focus(rows[index + 1].id) }
            return hasMacOSLine ? .focusMacOSLine : nil
        case .right: return row.hasChildren && !row.isExpanded ? .toggle(row.id) : nil
        case .left:
            if row.hasChildren, row.isExpanded { return .toggle(row.id) }
            return ProcessRowFocus.ancestors(of: index, in: rows).first.map(ProcessListCommand.focus)
        case .space: return row.canQuit ? .tick(row.id) : nil
        case .commandDelete: return row.canQuit ? .ask(row.id) : nil
        case .returnKey: return row.opensInPaseo ? .openInPaseo(row.id) : nil
        case .escape: return nil
        }
    }
}
