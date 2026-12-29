#if DEBUG
import PareCore
import SwiftUI

/// The Processes tab: a calm Mac, one short of memory, heavy swap, and readings macOS did not give.
extension SnapshotRenderer {
    static var processScenes: [Scene] {
        [
            Scene(name: "11-processes", destination: .processes) { show($0, SnapshotFixtures.calmReadings) },
            Scene(name: "11b-processes-pressure", destination: .processes) {
                show($0, SnapshotFixtures.pressureReadings, tree: SnapshotFixtures.heavyProcessTree)
            },
            Scene(name: "11d-processes-smallest", destination: .processes, width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight) {
                show($0, SnapshotFixtures.calmReadings)
            },
            Scene(name: "11e-processes-pressure-smallest", destination: .processes, width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight) {
                show($0, SnapshotFixtures.pressureReadings, tree: SnapshotFixtures.heavyProcessTree)
            },
            Scene(name: "11f-processes-unread", destination: .processes) { show($0, SnapshotFixtures.unreadReadings) },
            // The longest line under a verdict: two holders and a disk that is nearly full.
            Scene(name: "11g-processes-heavy-swap", destination: .processes) { store in
                store.processes.volumeUsage = {
                    VolumeUsage(name: "Macintosh HD", totalBytes: 245_000_000_000, availableBytes: LowDisk.limitBytes / 2)
                }
                show(store, SnapshotFixtures.heavySwapReadings, tree: SnapshotFixtures.heavyProcessTree)
            },
        ] + processRowScenes + processFilterScenes + processQuitScenes + processFocusScenes
            + processSuggestionScenes + processMacOSScenes
    }

    /// One suggestion ticked; `11b` and `11e` have them untouched.
    private static var processSuggestionScenes: [Scene] {
        let smallest = (width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight)
        return [
            Scene(name: "11P1-processes-suggestions-ticked", destination: .processes) { tickSuggestion($0) },
            Scene(name: "11P2-processes-suggestions-ticked-smallest", destination: .processes,
                  width: smallest.width, height: smallest.height) { tickSuggestion($0) },
            // Tall enough to see the whole card and rows below it.
            Scene(name: "11P3-processes-suggestions-largest-text", destination: .processes, width: smallest.width, height: 1_400,
                  root: { shell($0, zoom: TextZoomController.maxFactor) }) { tickSuggestion($0) },
        ]
    }

    private static func tickSuggestion(_ store: AppModelStore) {
        show(store, SnapshotFixtures.pressureReadings, tree: SnapshotFixtures.heavyProcessTree)
        store.processes.selectSuggestion(SnapshotFixtures.xcodeProcess)
    }

    /// Ticked rows and locks, the row under the pointer, the largest text, and no list at all.
    private static var processRowScenes: [Scene] {
        let smallest = (width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight)
        return [
            Scene(name: "11h-processes-selecting", destination: .processes, prepare: showTicked),
            Scene(name: "11i-processes-selecting-smallest", destination: .processes, width: smallest.width, height: smallest.height, prepare: showTicked),
            Scene(name: "11j-processes-hover-agent", destination: .processes, root: { shell($0, hovered: SnapshotFixtures.agentProcess) }) {
                show($0, SnapshotFixtures.calmReadings)
            },
            Scene(name: "11k-processes-hover-smallest", destination: .processes, width: smallest.width, height: smallest.height,
                  root: { shell($0, hovered: SnapshotFixtures.chromeProcess) }) {
                $0.processes.applySnapshotTree(SnapshotFixtures.processTree, expanded: [SnapshotFixtures.chromeProcess])
            },
            // Tall enough to see rows below the health card.
            Scene(name: "11l-processes-largest-text", destination: .processes, width: smallest.width, height: 1_100,
                  root: { shell($0, zoom: TextZoomController.maxFactor) }) {
                show($0, SnapshotFixtures.calmReadings)
            },
            Scene(name: "11m-processes-unavailable", destination: .processes) {
                $0.processes.applySnapshotFailure(readings: SnapshotFixtures.calmReadings)
            },
            Scene(name: "11n-processes-nothing-readable", destination: .processes) { $0.processes.applySnapshotFailure(readings: []) },
        ]
    }

    /// The keyboard on a row that may be quit, and on locked ones with their reason.
    private static var processFocusScenes: [Scene] {
        let smallest = (width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight)
        let rows: [(name: String, id: ProcessID)] = [
            ("11v-processes-focus", SnapshotFixtures.xcodeProcess), ("11w-processes-focus-locked", SnapshotFixtures.paseoProcess)
        ]
        return rows.flatMap { row in
            [
                Scene(name: row.name, destination: .processes, root: { shell($0, focused: row.id) }, prepare: showBranches),
                Scene(name: row.name + "-smallest", destination: .processes, width: smallest.width, height: smallest.height,
                      root: { shell($0, focused: row.id) }, prepare: showBranches),
            ]
        } + [
            // A locked agent keeps its project and Open in Paseo beside the reason.
            Scene(name: "11x-processes-focus-agent", destination: .processes,
                  root: { shell($0, focused: SnapshotFixtures.agentProcess) }) { show($0, SnapshotFixtures.calmReadings) },
            Scene(name: "11y-processes-focus-ticked", destination: .processes,
                  root: { shell($0, focused: SnapshotFixtures.xcodeProcess) }, prepare: showTicked),
            // No room beside the name: the reason gets its own line.
            Scene(name: "11z-processes-focus-locked-largest-text", destination: .processes, width: smallest.width, height: 1_100,
                  root: { shell($0, focused: SnapshotFixtures.paseoProcess, zoom: TextZoomController.maxFactor) }, prepare: showBranches),
        ]
    }

    /// Every top-level branch closed, so the smallest window still shows the focused row.
    private static func showBranches(_ store: AppModelStore) {
        store.processes.applySnapshotTree(SnapshotFixtures.processTree, expanded: [], readings: SnapshotFixtures.calmReadings)
    }

    /// Search, Many copies and what Smart Scan asked to show. `11b` and `11e` have the chips opened by pressure.
    private static var processFilterScenes: [Scene] {
        let smallest = (width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight)
        return [
            Scene(name: "11o-processes-search", destination: .processes) {
                show($0, SnapshotFixtures.calmReadings)
                $0.processes.query = "gitnexus"
            },
            Scene(name: "11p-processes-no-match", destination: .processes) {
                show($0, SnapshotFixtures.calmReadings)
                $0.processes.query = "figmaa"
            },
            // One of the three quit since the scan, and one holder sits under another.
            Scene(name: "11q-processes-from-scan", destination: .processes) {
                $0.processes.show(pids: [2000, 2001, 4000], seenAt: Date())
                show($0, SnapshotFixtures.calmReadings)
            },
            Scene(name: "11r-processes-from-scan-smallest", destination: .processes, width: smallest.width, height: smallest.height) {
                $0.processes.show(pids: [1102, 3200], seenAt: Date())
                show($0, SnapshotFixtures.calmReadings)
            },
            Scene(name: "11s-processes-from-scan-gone", destination: .processes) {
                $0.processes.show(pids: [4000], seenAt: Date())
                show($0, SnapshotFixtures.calmReadings)
            },
            // Tall enough to see rows below the health card.
            Scene(name: "11t-processes-search-largest-text", destination: .processes, width: smallest.width, height: 1_400,
                  root: { shell($0, zoom: TextZoomController.maxFactor) }) {
                show($0, SnapshotFixtures.pressureReadings, tree: SnapshotFixtures.heavyProcessTree)
                $0.processes.query = "gitnexus"
            },
            // No room for both cards: the page scrolls.
            Scene(name: "11u-processes-largest-text-smallest", destination: .processes, width: smallest.width, height: smallest.height,
                  root: { shell($0, zoom: TextZoomController.maxFactor) }) {
                show($0, SnapshotFixtures.pressureReadings, tree: SnapshotFixtures.heavyProcessTree)
            },
        ]
    }

    /// Two ticked apps among rows that can't be quit, with a browser open to show helpers without an icon.
    static func showTicked(_ store: AppModelStore) {
        store.processes.applySnapshotTree(
            SnapshotFixtures.heavyProcessTree, expanded: [SnapshotFixtures.paseoProcess, SnapshotFixtures.chromeProcess],
            readings: SnapshotFixtures.pressureReadings
        )
        store.processes.toggleSelection(SnapshotFixtures.xcodeProcess)
        store.processes.toggleSelection(SnapshotFixtures.slackProcess)
    }

    /// The whole shell, so what is set here sits inside the scale reader and wins over it.
    static func shell(_ store: AppModelStore, hovered: ProcessID? = nil, focused: ProcessID? = nil, zoom: CGFloat? = nil) -> AnyView {
        let shell = MainShellView(selection: .constant(.processes), models: store)
            .environment(\.snapshotHoveredProcess, hovered)
            .environment(\.snapshotFocusedProcess, focused)
        guard let zoom else { return AnyView(shell) }
        let scale = DisplayScale(sizeClass: .compact, baseFactor: DisplayScale.compactBase, userZoom: zoom)
        return AnyView(shell.environment(\.pareDisplayScale, scale))
    }

    static func show(
        _ store: AppModelStore, _ readings: [SystemVitalsReading], tree: ProcessTree = SnapshotFixtures.processTree
    ) {
        store.processes.applySnapshotTree(tree, expanded: SnapshotFixtures.processSnapshotExpanded, readings: readings)
    }
}
#endif
