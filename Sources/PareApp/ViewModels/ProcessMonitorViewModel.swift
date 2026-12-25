import Foundation
import PareCore

/// Drives the Processes tab; samples only while some window shows the tab and is visible.
@MainActor
final class ProcessMonitorViewModel: ObservableObject {
    static let refreshIntervalNanos: UInt64 = 2_500_000_000

    @Published private(set) var tree: ProcessTree = .empty
    @Published private(set) var kinds: [ProcessKindTotal] = []
    @Published private(set) var state: LoadState = .idle
    @Published private(set) var expanded: Set<ProcessID> = []
    /// Checked when the tab opens; hides "Open in Paseo" when the app is not installed.
    @Published private(set) var canOpenPaseo = false
    @Published private(set) var vitals: SystemVitalsReading?
    @Published private(set) var history = VitalsHistory()
    @Published private(set) var eligibility: [ProcessID: ProcessQuitEligibility] = [:]
    /// Processes ticked for Quit; only `.allowed` ones, pruned on every refresh.
    @Published var selection: Set<ProcessID> = []
    @Published var quitRequest: ProcessQuitRequest?
    @Published var forceQuitRequest: ProcessQuitRequest?
    @Published var isQuitting = false
    @Published var quitMessage: String?

    private let monitor: ProcessMonitor
    private let vitalsMonitor: SystemVitalsMonitor?
    private let paseo: PaseoLauncher
    let quitter: ProcessQuitter
    let makeQuitContext: () -> ProcessQuitContext
    private var refreshTask: Task<Void, Never>?
    /// Asked before a process is signalled; nil means go.
    var busyCheck: BusyCheck = { nil }
    /// One entry per window showing the tab, keyed by host: whether that window is visible.
    private var hosts: [UUID: Bool] = [:]

    init(
        monitor: ProcessMonitor = ProcessMonitor(),
        vitals: SystemVitalsMonitor? = SystemVitalsMonitor(),
        paseo: PaseoLauncher = .live,
        quitter: ProcessQuitter = ProcessQuitter(signaller: AppProcessSignaller()),
        makeQuitContext: @escaping () -> ProcessQuitContext = { ProcessQuitContext() }
    ) {
        self.monitor = monitor
        self.vitalsMonitor = vitals
        self.paseo = paseo
        self.quitter = quitter
        self.makeQuitContext = makeQuitContext
    }

    var rows: [ProcessRow] {
        ProcessRow.flatten(tree.roots, expanded: expanded)
    }

    var isRefreshing: Bool { refreshTask != nil }

    var showsQuitBar: Bool { !selection.isEmpty || isQuitting || quitMessage != nil }

    /// True while at least one window shows the tab and is not minimised, hidden or fully covered.
    var hasVisibleHost: Bool { hosts.values.contains(true) }

    func activate(host: UUID, visible: Bool) {
        updateHosts { $0[host] = visible }
    }

    func deactivate(host: UUID) {
        updateHosts { $0[host] = nil }
    }

    /// Ignored for hosts not showing the tab, so a late occlusion report cannot revive one.
    func setWindowVisible(_ visible: Bool, host: UUID) {
        guard hosts[host] != nil else { return }
        updateHosts { $0[host] = visible }
    }

    private func updateHosts(_ change: (inout [UUID: Bool]) -> Void) {
        let wasVisible = hasVisibleHost
        change(&hosts)
        guard hasVisibleHost != wasVisible else { return }
        if hasVisibleHost { start() } else { stop() }
    }

    func start() {
        #if DEBUG
        guard !isSnapshotPinned else { return }
        #endif
        guard refreshTask == nil else { return }
        canOpenPaseo = paseo.appURL() != nil
        if tree.roots.isEmpty { state = .loading }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshOnce()
                try? await Task.sleep(nanoseconds: Self.refreshIntervalNanos)
            }
        }
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
        if let vitalsMonitor { Task { await vitalsMonitor.close() } }
    }

    func refreshOnce() async {
        if let vitalsMonitor {
            let reading = await vitalsMonitor.refresh()
            if !Task.isCancelled {
                vitals = reading
                history = history.appending(reading, atNanos: clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
            }
        }
        do {
            let tree = try await monitor.refresh()
            guard !Task.isCancelled else { return }
            apply(tree)
            state = .loaded
        } catch {
            NSLog("Process sampling failed: \(error.localizedDescription)")
            state = .error("Can't read processes. Retrying.")
        }
    }

    private func apply(_ tree: ProcessTree) {
        self.tree = tree
        kinds = ProcessKindSummary.top(in: tree)
        eligibility = ProcessQuitPolicy.eligibility(in: tree, context: makeQuitContext())
        let allowed = selection.filter { eligibility[$0] == .allowed }
        if allowed != selection { selection = allowed }
        let live = expanded.intersection(Self.ids(in: tree.roots))
        if live != expanded { expanded = live }
    }

    private static func ids(in nodes: [ProcessNode]) -> Set<ProcessID> {
        nodes.reduce(into: []) { $0.insert($1.id); $0.formUnion(ids(in: $1.children)) }
    }

    func openInPaseo(_ agent: PaseoAgentInfo) {
        paseo.open(agentID: agent.id)
    }

    /// Opens every branch down to each process named `name`, so a chip shows where its copies run.
    func expandBranches(containing name: String) {
        func visit(_ node: ProcessNode, path: [ProcessID]) {
            if node.name == name { expanded.formUnion(path) }
            for child in node.children { visit(child, path: path + [node.id]) }
        }
        for root in tree.roots { visit(root, path: []) }
    }

    func toggle(_ id: ProcessID) {
        if expanded.contains(id) {
            expanded.remove(id)
        } else {
            expanded.insert(id)
        }
    }

    #if DEBUG
    private var isSnapshotPinned = false

    /// Snapshot renderer pins a fixture tree so appearing never samples real processes.
    func applySnapshotTree(_ fixture: ProcessTree, expanded ids: Set<ProcessID>) {
        isSnapshotPinned = true
        apply(fixture)
        expanded = ids
        canOpenPaseo = true
        vitals = SnapshotFixtures.vitals
        state = .loaded
    }
    #endif
}

/// One visible line of the outline.
struct ProcessRow: Identifiable, Equatable {
    let node: ProcessNode
    let depth: Int
    let isExpanded: Bool

    var id: ProcessID { node.id }
    var hasChildren: Bool { !node.children.isEmpty }

    /// Depth-first rows, descending only into expanded nodes.
    static func flatten(_ nodes: [ProcessNode], expanded: Set<ProcessID>, depth: Int = 0) -> [ProcessRow] {
        nodes.flatMap { node -> [ProcessRow] in
            let isExpanded = expanded.contains(node.id)
            let row = ProcessRow(node: node, depth: depth, isExpanded: isExpanded)
            guard isExpanded else { return [row] }
            return [row] + flatten(node.children, expanded: expanded, depth: depth + 1)
        }
    }
}
