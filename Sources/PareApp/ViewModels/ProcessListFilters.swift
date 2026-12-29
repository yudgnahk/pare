import Foundation
import PareCore

/// Processes a scan finding named, shown alone; a pid that now belongs to a later process is not one of them.
struct ProcessFocus: Equatable, Sendable {
    let pids: Set<Int32>
    /// Microseconds since 1970: a process started after this is not the one the scan saw.
    let startedBy: UInt64
    /// False until a sample taken after the request, because the last tree may be old.
    private(set) var isChecked = false

    init(pids: [Int32], seenAt: Date) {
        self.pids = Set(pids)
        startedBy = UInt64(max(0, seenAt.timeIntervalSince1970) * 1_000_000)
    }

    func checked() -> ProcessFocus {
        var next = self
        next.isChecked = true
        return next
    }

    func ids(in tree: ProcessTree) -> Set<ProcessID> {
        var ids: Set<ProcessID> = []
        tree.forEachNode { node in
            if pids.contains(node.id.pid), node.id.startMicros <= startedBy { ids.insert(node.id) }
        }
        return ids
    }

    /// The line above a list that shows `found` of them; nil when `emptyText` says it instead.
    func line(found: Int) -> String? {
        guard isChecked else { return "Looking for \(Self.count(pids.count)) from Smart Scan." }
        guard found > 0 else { return nil }
        let missing = pids.count - found
        let shown = "Showing \(Self.count(found)) from Smart Scan."
        return missing == 0 ? shown : shown + " \(missing) more quit or restarted since."
    }

    func emptyText(found: Int) -> String? {
        guard isChecked, found == 0 else { return nil }
        return (pids.count == 1 ? "This process has" : "These processes have") + " quit or restarted since the scan."
    }

    private static func count(_ count: Int) -> String {
        count == 1 ? "1 process" : "\(count) processes"
    }
}

/// Whether the Many copies chips are shown. It opens by itself when they matter, and only the user closes it.
struct ManyCopiesDisclosure: Equatable, Sendable {
    static let heavyKindBytes: UInt64 = 1 << 30

    private(set) var isOpen = false
    /// Closed by the user while the copies mattered, so it stays closed for the session.
    private var isDismissed = false

    static func matters(health: SystemHealth, kinds: [ProcessKindTotal]) -> Bool {
        health.isAboutMemory && kinds.contains { $0.footprintBytes >= heavyKindBytes }
    }

    func sampled(matters: Bool) -> ManyCopiesDisclosure {
        guard matters, !isDismissed else { return self }
        var next = self
        next.isOpen = true
        return next
    }

    func toggled(whileItMatters matters: Bool) -> ManyCopiesDisclosure {
        var next = self
        next.isOpen.toggle()
        if next.isOpen { next.isDismissed = false } else if matters { next.isDismissed = true }
        return next
    }
}
