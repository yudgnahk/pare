import AppKit
import SwiftUI

@main
struct PareApp: App {
    static let windowID = "main"

    @NSApplicationDelegateAdaptor(PareAppDelegate.self) private var appDelegate
    @StateObject private var models = AppModelStore()
    @StateObject private var textZoom = TextZoomController()

    var body: some Scene {
        WindowGroup("Pare", id: Self.windowID) {
            ContentView(models: models)
                // The store outlives every window, so the quit guard still sees a task after one closes.
                .modifier(QuitGuardConnection(delegate: appDelegate, tasks: models.tasks))
                .environmentObject(textZoom)
                .modifier(TextZoomKeyMonitor(zoom: textZoom))
                .frame(
                    minWidth: AppTheme.Window.minWidth,
                    maxWidth: .infinity,
                    minHeight: AppTheme.Window.minHeight,
                    maxHeight: .infinity
                )
        }
        // Full-bleed window like App B — no opaque black title bar strip.
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: AppTheme.Window.defaultWidth, height: AppTheme.Window.defaultHeight)
        .commands {
            WindowOpenerCommands(delegate: appDelegate)
            SettingsCommand()
            TextZoomCommands(zoom: textZoom)
            DiagnosticsExportCommands(scanViewModel: models.scan, tasks: models.tasks)
        }
    }
}

/// Applies the brand Dock icon once AppKit is ready (Info.plist also references AppIcon).
@MainActor
private final class PareAppDelegate: NSObject, NSApplicationDelegate {
    private var quitGuard: TaskQuitGuard?
    /// Works without a window; `WindowOpenerCommands` sets it.
    var openWindow: () -> Void = {}

    /// Called by each window that opens; only the first one of a start brings the notice.
    func connect(_ tasks: TaskCenter) {
        guard quitGuard == nil else { return }
        quitGuard = TaskQuitGuard(
            tasks: tasks, showWindow: { [weak self] in QuitWindow.bringForward { self?.openWindow() } },
            quit: { NSApp.terminate(nil) }
        )
        #if DEBUG
        guard !SnapshotRenderer.isRequested else { return }
        #endif
        StrandedAppNotice.showIfNeeded(in: tasks)
    }

    #if DEBUG
    func applicationWillFinishLaunching(_ notification: Notification) {
        SnapshotRenderer.goHeadlessIfRequested()
    }
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        PareBrandLogo.applyDockIconIfAvailable()
        #if DEBUG
        _ = SnapshotRenderer.runIfRequested()
        #endif
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Without a guard no window has opened yet, so nothing runs.
        quitGuard?.reply() ?? .terminateNow
    }
}

/// Hands the delegate a way to open a window when all of them are closed. The menus live as long as the app;
/// SwiftUI does not say that an action read in a window still works after that window closed.
private struct WindowOpenerCommands: Commands {
    let delegate: PareAppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        let _ = connect()
        CommandGroup(after: .newItem) {}
    }

    @MainActor
    private func connect() {
        delegate.openWindow = { [openWindow] in openWindow(id: PareApp.windowID) }
    }
}

/// Hands the delegate the store.
private struct QuitGuardConnection: ViewModifier {
    let delegate: PareAppDelegate
    let tasks: TaskCenter

    func body(content: Content) -> some View {
        content.onAppear { delegate.connect(tasks) }
    }
}


struct ContentView: View {
    let models: AppModelStore
    @State private var selection: AppDestination = .smartScan

    var body: some View {
        DisplayScaleReader {
            // Environment (displayScale) is applied inside the reader.
            MainShellView(selection: $selection, models: models)
        }
        .focusedSceneValue(\.destination, $selection)
    }
}

/// Shell that reads `displayScale` from the environment (inside DisplayScaleReader).
struct MainShellView: View {
    @Binding var selection: AppDestination
    let models: AppModelStore
    #if DEBUG
    /// Snapshot scenes draw routes that no real flow provides yet.
    var snapshotRoute: ((DetailRoute) -> AnyView?)? = nil
    #endif
    @Environment(\.pareDisplayScale) private var scale
    @State private var noticeHeight: CGFloat = 0

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(selection: $selection, volume: models.volume, tasks: models.tasks)
                .frame(width: max(200, AppTheme.Spacing.sidebarWidth * scale.spacingFactor))
                .frame(maxHeight: .infinity)

            ZStack {
                AppBackgroundView()
                // No `.id(selection)` here: it would destroy a screen's state on every tab switch.
                detailContent
                    .modifier(DetailRouteHost(tasks: models.tasks, destination: selection, screen: routeScreen))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.shellNoticeRoom, BottomBarLayout.room(noticeHeight: noticeHeight))
            .overlayPreferenceValue(BottomBarKey.self) { ShellNoticeHost(tasks: models.tasks, bars: $0) }
            .onPreferenceChange(ShellNoticeHeightKey.self) { noticeHeight = $0 }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DestinationShortcuts(selection: $selection))
        .modifier(TaskCenterReader(tasks: models.tasks, selection: $selection))
        .ignoresSafeArea()
    }

    /// Each task slice adds its screen here; nil keeps the page.
    @MainActor
    private func routeScreen(_ route: DetailRoute) -> AnyView? {
        #if DEBUG
        if let snapshotRoute { return snapshotRoute(route) }
        #endif
        switch route {
        case .task(.uninstall): return AnyView(UninstallTaskScreen(viewModel: models.apps, tasks: models.tasks))
        case .task(.brewBatch): return AnyView(BrewTaskScreen(viewModel: models.homebrew, tasks: models.tasks))
        case .task(.leaveHomebrew): return AnyView(BrewLeaveScreen(viewModel: models.homebrew, tasks: models.tasks))
        case .task(.brewCleanup): return AnyView(BrewCleanupScreen(viewModel: models.homebrew, tasks: models.tasks))
        case .task(.clean): return AnyView(CleanTaskScreen(model: models.cleanTask))
        case .task(.diskReview): return AnyView(CleanTaskScreen(model: models.diskClean))
        case .task(.appUpdates):
            return AnyView(UpdateTaskScreen(model: models.updates, homebrew: models.homebrew, tasks: models.tasks))
        case .page(let page): return pageScreen(page)
        }
    }

    /// A folder list closes in the destination that shows it; the id keeps each destination's page its own.
    @MainActor
    private func pageScreen(_ page: SubPage) -> AnyView {
        let destination = selection
        let close: () -> Void = { [tasks = models.tasks] in tasks.closePage(in: destination) }
        switch page {
        case .attention:
            return AnyView(AttentionDetailView(viewModel: models.scan, onShowProcesses: showProcesses, onBack: close))
        case .exclusions:
            return AnyView(ExclusionListPage(viewModel: models.exclusions, backTitle: destination.title, onBack: close)
                .id(destination))
        case .projectPaths:
            return AnyView(ProjectScanPathsPage(store: models.projectPathStore, backTitle: destination.title, onBack: close)
                .id(destination))
        }
    }

    @MainActor
    private func showProcesses(_ pids: [Int32]) {
        models.showProcesses(pids) { selection = $0 }
    }

    // Explicit: older toolchains do not infer main-actor isolation outside `body` and fail to compile.
    @MainActor
    @ViewBuilder
    private var detailContent: some View {
        switch selection {
        case .smartScan:
            ScanDashboardView(
                viewModel: models.scan, volume: models.volume,
                onClean: { [cleanTask = models.cleanTask] in cleanTask.open() },
                onShowAttention: { [tasks = models.tasks] in tasks.open(.attention, in: .smartScan) },
                onShowProcesses: showProcesses,
                onShowExclusions: { [tasks = models.tasks] in tasks.open(.exclusions, in: .smartScan) },
                onShowProjectPaths: { [tasks = models.tasks] in tasks.open(.projectPaths, in: .smartScan) }
            )
        case .apps:
            AppManagerView(viewModel: models.apps, homebrew: models.homebrew)
        case .homebrew:
            HomebrewManagerView(viewModel: models.homebrew)
        case .disk:
            DiskAnalyzerView(
                viewModel: models.disk,
                onRunSmartScan: {
                    selection = .smartScan
                    models.runSmartScanFromOtherPage()
                },
                onReviewAndClean: { [diskClean = models.diskClean] in diskClean.open() }
            )
        case .processes:
            ProcessesView(viewModel: models.processes, volume: models.volume)
        case .maintenance:
            MaintenanceView(viewModel: models.maintenance)
        case .history:
            HistoryView(viewModel: models.history) { [tasks = models.tasks] in tasks.show(.exportFailed($0)) }
        case .settings:
            SettingsView(
                cleanup: models.cleanup,
                onShowExclusions: { [tasks = models.tasks] in tasks.open(.exclusions, in: .settings) },
                onShowProjectPaths: { [tasks = models.tasks] in tasks.open(.projectPaths, in: .settings) }
            )
        }
    }
}
