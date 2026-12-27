import AppKit
import Combine
import Foundation
import PareCore

/// Drives the Processes tab; samples only while some window shows the tab and is visible.
@MainActor
final class ProcessMonitorViewModel: ObservableObject {
    /// Where the user may be about to click; rows hold their order meanwhile.
    enum ListAim: Hashable {
        case pointer, keyboard, suggestions
    }

    static let activeIntervalNanos: UInt64 = 3_000_000_000
    /// Under the 10 s baseline limit of `ProcessMonitor` and `SystemVitalsMonitor`, or CPU and quiet time would reset.
    static let inactiveIntervalNanos: UInt64 = 8_000_000_000

    /// The only published value, so a sample redraws the tab once.
    @Published private(set) var screen = ProcessScreenModel()
    private(set) var inputs = ProcessScreenInputs()
    /// Per window showing the tab.
    private(set) var rowFocus: [UUID: ProcessRowFocus] = [:]

    private let monitor: ProcessMonitor
    private let vitalsMonitor: SystemVitalsMonitor?
    private let paseo: PaseoLauncher
    let quitter: ProcessQuitter
    /// Reads Paseo's pid file, so a sample calls it off the main thread.
    let makeQuitContext: @Sendable () -> ProcessQuitContext
    /// Asked before a process is signalled; nil means go.
    var busyCheck: BusyCheck = { nil }
    /// VoiceOver hears each quit question, each result and each change of the verdict's severity once.
    var announce: @MainActor (String) -> Void = { TaskAnnouncer.post($0) }
    /// Read at each sample for the health verdict.
    var volumeUsage: () -> VolumeUsage? = { nil }

    /// One entry per window showing the tab, keyed by host: whether that window is visible.
    private var hosts: [UUID: Bool] = [:]
    private var aims: [UUID: Set<ListAim>] = [:]

    private let appIsActive: () -> Bool
    private let uptimeNanos: () -> UInt64
    private let sleep: @Sendable (UInt64) async -> Void
    private var isAppActive = true
    private var refreshTask: Task<Void, Never>?
    private var pause: Task<Void, Never>?
    private var lastSampleNanos: UInt64 = 0
    private var observers: Set<AnyCancellable> = []

    init(
        monitor: ProcessMonitor = ProcessMonitor(),
        vitals: SystemVitalsMonitor? = SystemVitalsMonitor(),
        paseo: PaseoLauncher = .live,
        quitter: ProcessQuitter = ProcessQuitter(signaller: AppProcessSignaller()),
        makeQuitContext: @escaping @Sendable () -> ProcessQuitContext = { ProcessQuitContext() },
        appIsActive: @escaping () -> Bool = { NSApplication.shared.isActive },
        uptimeNanos: @escaping () -> UInt64 = { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) },
        sleep: @escaping @Sendable (UInt64) async -> Void = { try? await Task.sleep(nanoseconds: $0) }
    ) {
        self.monitor = monitor
        self.vitalsMonitor = vitals
        self.paseo = paseo
        self.quitter = quitter
        self.makeQuitContext = makeQuitContext
        self.appIsActive = appIsActive
        self.uptimeNanos = uptimeNanos
        self.sleep = sleep
        for (name, isActive) in [(NSApplication.didBecomeActiveNotification, true), (NSApplication.didResignActiveNotification, false)] {
            NotificationCenter.default.publisher(for: name)
                .sink { [weak self] _ in self?.setAppActive(isActive) }
                .store(in: &observers)
        }
    }

    /// The one way anything on screen changes: one call, one publish.
    func update(_ change: (inout ProcessScreenInputs) -> Void) {
        var next = inputs
        change(&next)
        inputs = next
        let shown = screen
        let drawn = ProcessScreenModel(next)
        rowFocus = rowFocus.mapValues { focus in
            focus.following(from: shown.rows, to: drawn.rows) { next.eligibility[$0] != nil }
                .settled(rows: drawn.rows, hasMacOSLine: drawn.macOSLine != nil)
        }
        screen = drawn.ringing(rowFocus)
        announceNews(since: shown)
    }

    /// Nil when the list of this window is gone.
    func setRowFocus(_ focus: ProcessRowFocus?, host: UUID) {
        rowFocus[host] = focus
        let next = screen.ringing(rowFocus)
        if next.focusedRows != screen.focusedRows || next.focusedMacOSLines != screen.focusedMacOSLines { screen = next }
    }

    private func announceNews(since shown: ProcessScreenModel) {
        // The first reading is no change.
        if shown.vitals != nil, screen.health.severity != shown.health.severity {
            announce("\(screen.health.title). \(screen.health.detail)")
        }
        if let news = screen.quitBar?.announcement, news.key != shown.quitBar?.announcement?.key { announce(news.text) }
    }

    // MARK: - Tree, order and search

    var tree: ProcessTree { inputs.tree }
    var eligibility: [ProcessID: ProcessQuitEligibility] { inputs.eligibility }
    var expanded: Set<ProcessID> { inputs.expanded }
    /// Checked when the tab opens; hides "Open in Paseo" when the app is not installed.
    var canOpenPaseo: Bool { inputs.canOpenPaseo }

    var sort: ProcessSort {
        get { inputs.sort }
        set { update { $0 = $0.sorted(by: newValue) } }
    }

    /// Changes only which rows are drawn, never what is ticked or may be quit.
    var query: String {
        get { inputs.query }
        // A text field also writes back what it already shows, which must not end a focus.
        set { if newValue != inputs.query { update { $0 = $0.searching(newValue) } } }
    }

    /// Shows only the processes a scan saw at `seenAt`, or all of them by memory when it named none. Ticks nothing.
    func show(pids: [Int32], seenAt: Date) {
        update {
            $0 = pids.isEmpty ? $0.searching("").sorted(by: .memory) : $0.focusing(on: ProcessFocus(pids: pids, seenAt: seenAt))
        }
    }

    /// Ends a search or a focus.
    func showAll() {
        guard inputs.isFiltered || !query.isEmpty else { return }
        update { $0 = $0.searching("") }
    }

    func toggleCopies() {
        update { $0 = $0.togglingCopies() }
    }

    /// While a quit question is open this only answers Cancel.
    func toggleMacOS() {
        guard !cancelQuestion() else { return }
        update { $0 = $0.togglingMacOS() }
    }

    /// While a quit question is open this only answers Cancel.
    func toggle(_ id: ProcessID) {
        guard !cancelQuestion() else { return }
        update { $0 = $0.toggling(id) }
    }

    // MARK: - Row actions

    func openInPaseo(_ agent: PaseoAgentInfo) {
        paseo.open(agentID: agent.id)
    }

    func openInPaseo(_ id: ProcessID) {
        if let agent = tree.node(id)?.paseoAgent { openInPaseo(agent) }
    }

    /// The app holding the process, else its executable.
    func finderPath(of id: ProcessID) -> String? {
        tree.node(id)?.executablePath.map { ProcessQuitPolicy.outermostAppPath($0) ?? $0 }
    }

    // MARK: - Holding the order

    /// While true, rows keep their place so none moves under the pointer before a click.
    var isOrderFrozen: Bool {
        !aims.isEmpty || !selection.isEmpty || isAsking
    }

    /// Ignored for hosts not showing the tab, so a late report cannot hold the order for good.
    func setAiming(_ isAiming: Bool, at aim: ListAim, host: UUID) {
        guard hosts[host] != nil else { return }
        let current = aims[host] ?? []
        let next = isAiming ? current.union([aim]) : current.subtracting([aim])
        aims[host] = next.isEmpty ? nil : next
    }

    // MARK: - Visibility

    var isRefreshing: Bool { refreshTask != nil }

    /// True while at least one window shows the tab and is not minimised, hidden or fully covered.
    var hasVisibleHost: Bool { hosts.values.contains(true) }

    /// At least one window shows the tab, visible or not.
    var isShown: Bool { !hosts.isEmpty }

    func isShown(in host: UUID) -> Bool { hosts[host] != nil }

    func activate(host: UUID, visible: Bool) {
        updateHosts { $0[host] = visible }
    }

    /// Also a tab switch and a closed window: both answer Cancel.
    func deactivate(host: UUID) {
        guard hosts[host] != nil else { return }
        aims[host] = nil
        setRowFocus(nil, host: host)
        updateHosts { $0[host] = nil }
        leaveQuitBar()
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

    // MARK: - Sampling

    var sampleIntervalNanos: UInt64 { isAppActive ? Self.activeIntervalNanos : Self.inactiveIntervalNanos }

    /// Ends the current pause, so the next sample is timed by the new interval, not the old one.
    func setAppActive(_ isActive: Bool) {
        guard isActive != isAppActive else { return }
        isAppActive = isActive
        pause?.cancel()
    }

    func start() {
        #if DEBUG
        guard !isSnapshotPinned else { return }
        #endif
        guard refreshTask == nil else { return }
        isAppActive = appIsActive()
        let canOpenPaseo = paseo.appURL() != nil
        update {
            $0.canOpenPaseo = canOpenPaseo
            if $0.tree.roots.isEmpty { $0.loadState = .loading }
        }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled, self != nil {
                await self?.refreshOnce()
                while !Task.isCancelled, let pause = self?.pauseBeforeNextSample() { await pause.value }
            }
        }
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
        pause?.cancel()
        pause = nil
    }

    /// Nil when a sample is due; counted from the end of the last one, so a slow Mac still gets its rest.
    private func pauseBeforeNextSample() -> Task<Void, Never>? {
        let waited = uptimeNanos() &- lastSampleNanos
        guard waited < sampleIntervalNanos else { return nil }
        let left = sampleIntervalNanos - waited
        let task = Task { [sleep] in await sleep(left) }
        pause = task
        return task
    }

    /// A process list with what may be quit in it; always made from the same tree.
    private struct Sample {
        let tree: ProcessTree
        let eligibility: [ProcessID: ProcessQuitEligibility]

        /// Always the whole tree: a filtered one could hide a Paseo agent under a process.
        init(_ tree: ProcessTree, context: ProcessQuitContext) {
            self.tree = tree
            eligibility = ProcessQuitPolicy.eligibility(in: tree, context: context)
        }
    }

    /// Off the main thread: the policy walks the whole tree and looks up app bundles.
    private nonisolated static func judge(
        _ tree: ProcessTree, makeContext: @Sendable () -> ProcessQuitContext
    ) async -> Sample {
        Sample(tree, context: makeContext())
    }

    /// Reads vitals and processes, then publishes both together.
    func refreshOnce() async {
        defer { lastSampleNanos = uptimeNanos() }
        let reading = await vitalsMonitor?.refresh()
        let sample: Result<Sample, Error>
        do {
            sample = .success(await Self.judge(try await monitor.refresh(), makeContext: makeQuitContext))
        } catch {
            sample = .failure(error)
        }
        guard !Task.isCancelled else { return }
        apply(sample, reading: reading)
    }

    private func apply(_ sample: Result<Sample, Error>, reading: SystemVitalsReading?) {
        let keepingOrder = isOrderFrozen
        update {
            if let reading {
                $0.vitals = reading
                $0.history = $0.history.appending(reading, atNanos: uptimeNanos())
            }
            $0.volume = volumeUsage()
            $0.sampledAt = Date()
            switch sample {
            case .success(let sample):
                $0 = $0.taking(sample.tree, eligibility: sample.eligibility, keepingOrder: keepingOrder)
                $0.loadState = .loaded
            case .failure(let error):
                NSLog("Process sampling failed: \(error.localizedDescription)")
                $0.loadState = .error("Can't read processes. Retrying.")
            }
        }
    }

    #if DEBUG
    private var isSnapshotPinned = false

    /// Snapshot renderer pins a fixture tree so appearing never samples real processes. The last reading is the current one.
    func applySnapshotTree(
        _ fixture: ProcessTree, expanded ids: Set<ProcessID>, readings: [SystemVitalsReading] = [SnapshotFixtures.vitals]
    ) {
        isSnapshotPinned = true
        let earlier = readings.dropLast()
        if !earlier.isEmpty {
            update { $0.history = earlier.reduce($0.history) { $0.appending($1, atNanos: uptimeNanos()) } }
        }
        apply(.success(Sample(fixture, context: makeQuitContext())), reading: readings.last)
        update {
            $0.expanded = ids
            $0.canOpenPaseo = true
        }
    }

    /// Readings, but no process list.
    func applySnapshotFailure(readings: [SystemVitalsReading]) {
        applySnapshotTree(.empty, expanded: [], readings: readings)
        apply(.failure(CancellationError()), reading: nil)
    }
    #endif
}
