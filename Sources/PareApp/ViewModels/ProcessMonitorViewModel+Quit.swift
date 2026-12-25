import Foundation
import PareCore

/// What a Quit or Force Quit sheet is about to act on.
struct ProcessQuitRequest: Identifiable, Equatable {
    struct Target: Equatable {
        let id: ProcessID
        let name: String
    }

    let id = UUID()
    let targets: [Target]
    /// Branch memory of the targets, counting a ticked child of a ticked parent once.
    let memoryBytes: UInt64
}

extension ProcessMonitorViewModel {
    func canSelect(_ id: ProcessID) -> Bool {
        eligibility[id] == .allowed
    }

    func toggleSelection(_ id: ProcessID) {
        guard canSelect(id) else { return }
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    func clearSelection() {
        selection = []
    }

    /// Opens the confirmation for the ticked processes, or for `only` from a row menu.
    func requestQuit(only id: ProcessID? = nil) {
        guard !isQuitting else { return }
        let ids = id.map { canSelect($0) ? [$0] : [] } ?? selection
        guard !ids.isEmpty else { return }
        if let running = busyCheck() {
            quitMessage = TaskBusyText.waiting(for: running)
            return
        }
        quitMessage = nil
        quitRequest = makeRequest(for: ids)
    }

    func confirmQuit() {
        guard let request = quitRequest, !isQuitting else { return }
        guard !refusesWhileBusy() else { return }
        quitRequest = nil
        let ids = request.targets.map(\.id)
        isQuitting = true
        Task {
            let outcomes = await quitter.quit(ids, context: makeQuitContext())
            let signalled = ids.filter { outcomes[$0] == .signalled }
            let survivors = Set(await quitter.survivors(of: signalled))
            selection.subtract(ids)
            quitMessage = Self.summary(outcomes, survivors: survivors.count)
            let left = request.targets.filter { survivors.contains($0.id) }
            if !left.isEmpty {
                forceQuitRequest = ProcessQuitRequest(targets: left, memoryBytes: memory(of: Set(left.map(\.id))))
            }
            isQuitting = false
            await refreshOnce()
        }
    }

    func confirmForceQuit() {
        guard let request = forceQuitRequest, !isQuitting else { return }
        guard !refusesWhileBusy() else { return }
        forceQuitRequest = nil
        let ids = request.targets.map(\.id)
        isQuitting = true
        Task {
            let outcomes = await quitter.forceQuit(ids, context: makeQuitContext())
            let signalled = ids.filter { outcomes[$0] == .signalled }
            let survivors = await quitter.survivors(of: signalled, timeoutNanos: 2_000_000_000)
            quitMessage = Self.summary(outcomes, survivors: survivors.count)
            isQuitting = false
            await refreshOnce()
        }
    }

    /// Closes the question and says why in the quit bar; nothing is signalled.
    private func refusesWhileBusy() -> Bool {
        guard let running = busyCheck() else { return false }
        quitRequest = nil
        forceQuitRequest = nil
        quitMessage = TaskBusyText.waiting(for: running)
        return true
    }

    private func makeRequest(for ids: Set<ProcessID>) -> ProcessQuitRequest {
        var targets: [ProcessQuitRequest.Target] = []
        Self.walk(tree.roots) { node in
            if ids.contains(node.id) { targets.append(.init(id: node.id, name: node.name)) }
        }
        return ProcessQuitRequest(targets: targets, memoryBytes: memory(of: ids))
    }

    func memory(of ids: Set<ProcessID>) -> UInt64 {
        func total(_ nodes: [ProcessNode]) -> UInt64 {
            nodes.reduce(0) { sum, node in
                sum + (ids.contains(node.id) ? node.branchFootprintBytes : total(node.children))
            }
        }
        return total(tree.roots)
    }

    private static func walk(_ nodes: [ProcessNode], _ visit: (ProcessNode) -> Void) {
        for node in nodes {
            visit(node)
            walk(node.children, visit)
        }
    }

    /// "Quit 3. 1 still running." in one short line.
    static func summary(_ outcomes: [ProcessID: ProcessQuitOutcome], survivors: Int) -> String {
        let done = outcomes.values.filter { $0 == .signalled || $0 == .gone }.count - survivors
        let refused = outcomes.count - done - survivors
        var parts = done > 0 ? ["Quit \(done)."] : []
        if survivors > 0 { parts.append("\(survivors) still running.") }
        if refused > 0 { parts.append("\(refused) refused.") }
        return parts.isEmpty ? "Nothing to quit." : parts.joined(separator: " ")
    }
}
