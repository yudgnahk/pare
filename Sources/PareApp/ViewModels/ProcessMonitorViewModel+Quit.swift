import Foundation
import PareCore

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

    var quitResult: ProcessQuitResult? {
        get { inputs.quitResult }
        set { update { $0.quitResult = newValue } }
    }

    var isAsking: Bool { inputs.isAsking }
    var isQuitting: Bool { inputs.quitting != nil }
    var showsQuitBar: Bool { screen.quitBar != nil }

    func canSelect(_ id: ProcessID) -> Bool {
        eligibility[id] == .allowed
    }

    /// While a question is open this only answers Cancel. A new tick ends the last result.
    func toggleSelection(_ id: ProcessID) {
        guard !cancelQuestion(), canSelect(id) else { return }
        update {
            $0.selection.formSymmetricDifference([id])
            // During a force quit the result still collects the quit before it.
            if $0.selection.contains(id), $0.quitting == nil { $0.quitResult = nil }
        }
    }

    /// A suggestion's `Select`: the row's checkbox, but it never unticks, and ends a filter that hides the row.
    func selectSuggestion(_ id: ProcessID) {
        guard !cancelQuestion(), canSelect(id) else { return }
        if !screen.rows.contains(where: { $0.id == id }) { showAll() }
        if !selection.contains(id) { toggleSelection(id) }
    }

    func clearSelection() {
        guard !cancelQuestion() else { return }
        update { $0.selection = [] }
    }

    // MARK: - Asking

    /// Asks about the ticked processes, or about `only` from a row, whose question leaves the ticks alone.
    func requestQuit(only id: ProcessID? = nil) {
        guard !isQuitting, !isAsking else { return }
        let ids = id.map { canSelect($0) ? [$0] : [] } ?? selection
        guard !ids.isEmpty, !refusesWhileBusy() else { return }
        update {
            $0.quitResult = nil
            $0.quitRequest = $0.makeRequest(targets: $0.targets(ids))
        }
    }

    /// The safe answer: Cancel, Esc, Return, a click elsewhere or leaving the page. False when nothing was asked.
    @discardableResult
    func cancelQuestion() -> Bool {
        guard isAsking else { return false }
        update {
            $0.quitRequest = nil
            $0.forceQuitRequest = nil
        }
        return true
    }

    /// Done; the ticks the user still has come back.
    func dismissQuitResult() {
        guard !isQuitting, quitResult != nil else { return }
        quitResult = nil
    }

    /// Esc: the open question first, then a filtered list, then the ticks.
    func escape() {
        if cancelQuestion() { return }
        if inputs.isFiltered || !query.isEmpty { showAll() } else { clearSelection() }
    }

    /// Leaving is no answer to an open question, and a result is read once.
    func leaveQuitBar() {
        cancelQuestion()
        if !isShown { dismissQuitResult() }
    }

    // MARK: - Answering

    func confirmQuit() {
        guard let request = quitRequest, !isQuitting else { return }
        guard !refusesWhileBusy() else { return }
        let usedBefore = inputs.vitals?.memoryUsedBytes
        let progress = begin(request, isForced: false)
        let ids = request.targets.map(\.id)
        Task {
            let outcomes = await quitter.quit(ids, context: makeQuitContext())
            let alive = await survivors(of: outcomes, among: ids, seconds: progress.waitSeconds)
            await finish(request, outcomes: outcomes, survivors: alive, usedBefore: usedBefore, asksAgain: true)
        }
    }

    /// The second answer: only for processes that were asked to quit and are still running.
    func confirmForceQuit() {
        guard let request = forceQuitRequest, !isQuitting else { return }
        guard !refusesWhileBusy() else { return }
        let usedBefore = inputs.vitals?.memoryUsedBytes
        let progress = begin(request, isForced: true)
        let ids = request.targets.map(\.id)
        Task {
            let outcomes = await quitter.forceQuit(ids, context: makeQuitContext())
            let alive = await survivors(of: outcomes, among: ids, seconds: progress.waitSeconds)
            await finish(request, outcomes: outcomes, survivors: alive, usedBefore: usedBefore, asksAgain: false)
        }
    }

    private func begin(_ request: ProcessQuitRequest, isForced: Bool) -> ProcessQuitProgress {
        let progress = ProcessQuitProgress(targets: request.targets, isForced: isForced)
        update {
            $0.quitRequest = nil
            $0.forceQuitRequest = nil
            $0.quitting = progress
        }
        return progress
    }

    private func survivors(
        of outcomes: [ProcessID: ProcessQuitOutcome], among ids: [ProcessID], seconds: UInt64
    ) async -> Set<ProcessID> {
        for (id, outcome) in outcomes {
            if case .failed(let code) = outcome { NSLog("Quitting pid \(id.pid) failed: errno \(code)") }
        }
        let signalled = ids.filter { outcomes[$0] == .signalled }
        return Set(await quitter.survivors(of: signalled, timeoutNanos: seconds * 1_000_000_000))
    }

    /// Samples first, so the freed memory is measured and a second question reads the current tree.
    private func finish(
        _ request: ProcessQuitRequest, outcomes: [ProcessID: ProcessQuitOutcome], survivors: Set<ProcessID>,
        usedBefore: UInt64?, asksAgain: Bool
    ) async {
        await refreshOnce()
        let entries = ProcessQuitResult.entries(request.targets, outcomes: outcomes, survivors: survivors)
        let freed = ProcessQuitResult.freed(from: usedBefore, to: inputs.vitals?.memoryUsedBytes)
        let left = request.targets.filter { survivors.contains($0.id) }
        // Nobody sees a question on a tab that was left; the result waits there and says what still runs.
        let asks = asksAgain && isShown && !left.isEmpty
        update {
            $0.quitting = nil
            $0.selection.subtract(request.targets.map(\.id))
            $0.quitResult = ($0.quitResult ?? ProcessQuitResult()).adding(entries, freedBytes: freed)
            if asks { $0.forceQuitRequest = $0.makeRequest(targets: left) }
            $0 = $0.droppingLostTargets()
        }
    }

    /// Closes the question and says why in the quit bar; nothing is signalled.
    private func refusesWhileBusy() -> Bool {
        guard let running = busyCheck() else { return false }
        update {
            // A refused force quit keeps what the quit before it did.
            let earlier = $0.forceQuitRequest == nil ? nil : $0.quitResult
            $0.quitRequest = nil
            $0.forceQuitRequest = nil
            $0.quitResult = (earlier ?? ProcessQuitResult()).refused(TaskBusyText.waiting(for: running))
        }
        return true
    }
}

extension ProcessScreenInputs {
    var isAsking: Bool { quitRequest != nil || forceQuitRequest != nil }

    /// The processes the bar asks about or is quitting.
    var quitTargets: Set<ProcessID> {
        let targets = quitting?.targets ?? forceQuitRequest?.targets ?? quitRequest?.targets ?? []
        return Set(targets.map(\.id))
    }

    /// Nil hides the bar. A running quit comes first, then the open question, the last result and the ticks.
    var quitBar: ProcessQuitBarModel.State? {
        if let quitting { return .quitting(quitting) }
        if let forceQuitRequest { return .askForce(forceQuitRequest) }
        if let quitRequest { return .ask(quitRequest) }
        if let quitResult { return .result(quitResult) }
        if selection.isEmpty { return nil }
        return .selected(names: targets(selection).map(\.name), memoryBytes: tree.branchFootprint(of: selection))
    }

    /// From the whole tree and in its order, so a search hides no name.
    func targets(_ ids: Set<ProcessID>) -> [ProcessQuitRequest.Target] {
        var targets: [ProcessQuitRequest.Target] = []
        tree.forEachNode { node in
            if ids.contains(node.id) { targets.append(.init(id: node.id, name: node.name)) }
        }
        return targets
    }

    func makeRequest(id: UUID = UUID(), targets: [ProcessQuitRequest.Target]) -> ProcessQuitRequest {
        let ids = Set(targets.map(\.id))
        return ProcessQuitRequest(
            id: id, targets: targets,
            memoryBytes: tree.branchFootprint(of: ids), residentBytes: tree.branchResident(of: ids),
            hasChildren: ids.contains { tree.node($0)?.children.isEmpty == false }
        )
    }

    /// A target that may no longer be quit leaves its question; an emptied question closes and says why.
    func droppingLostTargets() -> ProcessScreenInputs {
        var next = self
        if let question = quitRequest {
            next.quitRequest = remaining(of: question)
            if next.quitRequest == nil { next.quitResult = ProcessQuitResult().adding(losses(in: question)) }
        }
        if let question = forceQuitRequest {
            next.forceQuitRequest = remaining(of: question)
            // These were asked to quit before, so one that is gone did quit.
            let ended = losses(in: question).map { loss in
                loss.problem == .leftBefore ? ProcessQuitResult.Entry(target: loss.target, problem: nil) : loss
            }
            if !ended.isEmpty { next.quitResult = (quitResult ?? ProcessQuitResult()).adding(ended) }
        }
        return next
    }

    private func remaining(of question: ProcessQuitRequest) -> ProcessQuitRequest? {
        let targets = question.targets.filter { eligibility[$0.id] == .allowed }
        if targets.count == question.targets.count { return question }
        return targets.isEmpty ? nil : makeRequest(id: question.id, targets: targets)
    }

    private func losses(in question: ProcessQuitRequest) -> [ProcessQuitResult.Entry] {
        question.targets.compactMap { target in
            ProcessQuitProblem(losing: eligibility[target.id]).map { ProcessQuitResult.Entry(target: target, problem: $0) }
        }
    }
}
