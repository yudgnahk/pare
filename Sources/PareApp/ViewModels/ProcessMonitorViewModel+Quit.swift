import Foundation
import PareCore

/// What a Quit or Force Quit sheet is about to act on.
struct ProcessQuitRequest: Identifiable, Equatable {
    struct Target: Equatable {
        let id: ProcessID
        let name: String
    }

    let id: UUID
    let targets: [Target]
    /// Branch memory of the targets, counting a ticked child of a ticked parent once.
    let memoryBytes: UInt64

    /// Pass `id` to change an open question without asking it again.
    init(id: UUID = UUID(), targets: [Target], memoryBytes: UInt64) {
        self.id = id
        self.targets = targets
        self.memoryBytes = memoryBytes
    }
}

extension ProcessMonitorViewModel {
    /// Processes ticked for Quit; only `.allowed` ones, pruned on every sample.
    var selection: Set<ProcessID> { inputs.selection }

    var quitRequest: ProcessQuitRequest? {
        get { inputs.quitRequest }
        set { update { $0.quitRequest = newValue } }
    }

    var forceQuitRequest: ProcessQuitRequest? {
        get { inputs.forceQuitRequest }
        set { update { $0.forceQuitRequest = newValue } }
    }

    var isQuitting: Bool {
        get { inputs.isQuitting }
        set { update { $0.isQuitting = newValue } }
    }

    var quitMessage: String? {
        get { inputs.quitMessage }
        set { update { $0.quitMessage = newValue } }
    }

    var showsQuitBar: Bool { !selection.isEmpty || isQuitting || quitMessage != nil }

    func canSelect(_ id: ProcessID) -> Bool {
        eligibility[id] == .allowed
    }

    func toggleSelection(_ id: ProcessID) {
        guard canSelect(id) else { return }
        update { $0.selection.formSymmetricDifference([id]) }
    }

    func clearSelection() {
        update { $0.selection = [] }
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
        update {
            $0.quitMessage = nil
            $0.quitRequest = $0.makeRequest(for: ids)
        }
    }

    func confirmQuit() {
        guard let request = quitRequest, !isQuitting else { return }
        guard !refusesWhileBusy() else { return }
        update {
            $0.quitRequest = nil
            $0.isQuitting = true
        }
        let ids = request.targets.map(\.id)
        Task {
            let outcomes = await quitter.quit(ids, context: makeQuitContext())
            let signalled = ids.filter { outcomes[$0] == .signalled }
            let survivors = Set(await quitter.survivors(of: signalled))
            let left = request.targets.filter { survivors.contains($0.id) }
            update {
                $0.selection.subtract(ids)
                $0.quitMessage = Self.summary(outcomes, survivors: survivors.count)
                if !left.isEmpty {
                    $0.forceQuitRequest = ProcessQuitRequest(
                        targets: left, memoryBytes: $0.tree.branchFootprint(of: survivors)
                    )
                }
                $0.isQuitting = false
            }
            await refreshOnce()
        }
    }

    func confirmForceQuit() {
        guard let request = forceQuitRequest, !isQuitting else { return }
        guard !refusesWhileBusy() else { return }
        update {
            $0.forceQuitRequest = nil
            $0.isQuitting = true
        }
        let ids = request.targets.map(\.id)
        Task {
            let outcomes = await quitter.forceQuit(ids, context: makeQuitContext())
            let signalled = ids.filter { outcomes[$0] == .signalled }
            let survivors = await quitter.survivors(of: signalled, timeoutNanos: 2_000_000_000)
            update {
                $0.quitMessage = Self.summary(outcomes, survivors: survivors.count)
                $0.isQuitting = false
            }
            await refreshOnce()
        }
    }

    /// Closes the question and says why in the quit bar; nothing is signalled.
    private func refusesWhileBusy() -> Bool {
        guard let running = busyCheck() else { return false }
        update {
            $0.quitRequest = nil
            $0.forceQuitRequest = nil
            $0.quitMessage = TaskBusyText.waiting(for: running)
        }
        return true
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

extension ProcessScreenInputs {
    func makeRequest(for ids: Set<ProcessID>) -> ProcessQuitRequest {
        var targets: [ProcessQuitRequest.Target] = []
        tree.forEachNode { node in
            if ids.contains(node.id) { targets.append(.init(id: node.id, name: node.name)) }
        }
        return ProcessQuitRequest(targets: targets, memoryBytes: tree.branchFootprint(of: ids))
    }

    /// A target that may no longer be quit leaves its question; an emptied question closes and says why.
    func droppingLostTargets() -> ProcessScreenInputs {
        var next = self
        if let question = quitRequest {
            next.quitRequest = remaining(of: question)
            if next.quitRequest == nil { next.quitMessage = "Nothing was quit. " + lossReason(question.targets) }
        }
        if let question = forceQuitRequest {
            next.forceQuitRequest = remaining(of: question)
            if next.forceQuitRequest == nil { next.quitMessage = forceQuitClosing(question.targets) }
        }
        return next
    }

    private func remaining(of question: ProcessQuitRequest) -> ProcessQuitRequest? {
        let targets = question.targets.filter { eligibility[$0.id] == .allowed }
        if targets.count == question.targets.count { return question }
        guard !targets.isEmpty else { return nil }
        return ProcessQuitRequest(
            id: question.id, targets: targets, memoryBytes: tree.branchFootprint(of: Set(targets.map(\.id)))
        )
    }

    /// The first target's reason and how many more there are.
    private func lossReason(_ targets: [ProcessQuitRequest.Target]) -> String {
        guard let first = targets.first else { return "" }
        let reason = eligibility[first.id]?.lockReason.map { "\(first.name): \($0)" } ?? "\(first.name) is no longer running."
        return targets.count == 1 ? reason : reason + " \(targets.count - 1) more."
    }

    /// These were asked to quit before, so one that is gone did quit.
    private func forceQuitClosing(_ targets: [ProcessQuitRequest.Target]) -> String {
        let blocked = targets.filter { eligibility[$0.id] != nil }
        if !blocked.isEmpty { return "Nothing was force quit. " + lossReason(blocked) }
        return targets.count == 1 ? "\(targets[0].name) has quit." : "\(targets.count) processes have quit."
    }
}
