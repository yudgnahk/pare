import Foundation

/// What the uninstall task knows about one app's system files; pure.
public struct SystemFilesGuide: Sendable, Equatable {
    public let items: [SystemItem]
    /// Paths that are no longer there.
    public let gone: Set<String>
    /// Paths whose job launchd reported as running at the last check.
    public let running: Set<String>
    public let uninstaller: VendorUninstaller?

    public init(items: [SystemItem], gone: Set<String> = [], running: Set<String> = [], uninstaller: VendorUninstaller? = nil) {
        self.items = items
        self.gone = gone
        self.running = running
        self.uninstaller = uninstaller
    }

    public var owned: [SystemItem] { items.filter { $0.ownership == .owned } }

    /// Owned files still there, one list per folder: the only paths Pare hands to Finder as a selection.
    public var finderSelections: [[String]] {
        let present = owned.map(\.path).filter { !gone.contains($0) }
        let byFolder = Dictionary(grouping: present) { ($0 as NSString).deletingLastPathComponent }
        return byFolder.keys.sorted().compactMap { byFolder[$0] }
    }

    /// False when there was never an owned file: nothing was removed then.
    public var allOwnedGone: Bool {
        !owned.isEmpty && owned.allSatisfy { gone.contains($0.path) }
    }

    /// A job of an owned file still runs, whether its file is there or not.
    public var needsRestart: Bool {
        owned.contains { running.contains($0.path) }
    }
}

/// Reads an app's system files for the uninstall task; a fake in tests.
public protocol SystemFilesInspecting: Sendable {
    /// Nil when the app has no system files.
    func guide(for app: InstalledApp, leftovers: [AppLeftover], installed: [InstalledApp]) async -> SystemFilesGuide?
    /// The same files and classes, with what is gone, what runs and the uninstaller read again.
    func refreshed(_ guide: SystemFilesGuide, for app: InstalledApp) async -> SystemFilesGuide
    func uninstaller(for app: InstalledApp) -> VendorUninstaller?
}

public struct SystemFilesInspector: SystemFilesInspecting {
    private let reader: SystemItemReader
    private let advisor: SystemItemAdvisor
    private let runCheck: SystemItemRunCheck
    private let finder: VendorUninstallerFinder

    public init(
        reader: SystemItemReader = .live, runCheck: SystemItemRunCheck = SystemItemRunCheck(),
        finder: VendorUninstallerFinder? = nil
    ) {
        self.reader = reader
        advisor = SystemItemAdvisor(reader: reader)
        self.runCheck = runCheck
        self.finder = finder ?? VendorUninstallerFinder(reader: reader)
    }

    public func guide(for app: InstalledApp, leftovers: [AppLeftover], installed: [InstalledApp]) async -> SystemFilesGuide? {
        let items = advisor.advise(leftovers: leftovers, of: app, installed: installed)
        guard !items.isEmpty else { return nil }
        return await refreshed(SystemFilesGuide(items: items), for: app)
    }

    public func refreshed(_ guide: SystemFilesGuide, for app: InstalledApp) async -> SystemFilesGuide {
        // Only a path that is certainly absent is gone; an unreadable one is still there.
        let gone = Set(guide.items.map(\.path).filter { reader.kind($0) == .missing })
        let running = await runCheck.running(among: guide.items)
        return SystemFilesGuide(items: guide.items, gone: gone, running: running, uninstaller: finder.find(for: app))
    }

    public func uninstaller(for app: InstalledApp) -> VendorUninstaller? { finder.find(for: app) }
}
