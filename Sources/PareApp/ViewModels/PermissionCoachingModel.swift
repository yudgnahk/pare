import AppKit
import Foundation
import PareCore

/// How to present empty-scan coaching when reclaimable bytes are ~0.
enum EmptyScanCoachingStyle: Equatable {
    /// Live probe still says FDA is denied.
    case likelyMissingFDA
    /// Last scan ran without FDA; access is now granted — user must rescan.
    case permissionsUpdatedNeedsRescan
    /// Scan had access (or unknown); nothing reclaimable matched.
    case genuinelyEmpty
}

/// Full Disk Access state shared by the scan dashboard and Settings.
@MainActor
final class PermissionCoachingModel: ObservableObject {
    /// Heuristic Full Disk Access status for coaching banners (live probe).
    @Published private(set) var status: FullDiskAccessStatus = .unknown
    /// Show FDA coaching when access looks missing and the user has not dismissed the card.
    @Published private(set) var showBanner: Bool = false
    /// Saved, because macOS quits Pare at the last step and the steps must be open on the next launch.
    @Published private(set) var stepsOpen: Bool = false
    /// FDA status observed when the last successful scan finished (not live).
    private(set) var statusAtLastScan: FullDiskAccessStatus = .unknown

    static let bannerDismissedKey = "pare.fdaCoaching.dismissed"
    static let stepsOpenKey = "pare.fdaCoaching.stepsOpen"

    private let defaults: UserDefaults
    private let liveFlow: FullDiskAccessGuide.Flow
    private let liveAppLocation: FullDiskAccessGuide.AppLocation
    private let appURL: URL
    private let probe: () -> FullDiskAccessStatus
    private let open: (URL) -> Bool

    #if DEBUG
    /// What the snapshot renderer shows, so pictures never read or write the real defaults.
    struct SnapshotState {
        var status: FullDiskAccessStatus
        var flow: FullDiskAccessGuide.Flow = .listed
        var stepsOpen = false
        var appLocation: FullDiskAccessGuide.AppLocation = .applications
        /// The user chose Not Now, so the results show the warning line.
        var bannerDismissed = false
    }

    static var snapshotOverride: SnapshotState?
    #endif

    /// Everything is injectable so tests never touch the real defaults, probe or System Settings.
    init(
        defaults: UserDefaults = .standard,
        osVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
        appURL: URL = Bundle.main.bundleURL,
        probe: @escaping () -> FullDiskAccessStatus = { FullDiskAccessChecker.status() },
        open: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) {
        self.defaults = defaults
        self.liveFlow = FullDiskAccessGuide.flow(for: osVersion)
        self.liveAppLocation = FullDiskAccessGuide.location(ofApp: appURL)
        self.appURL = appURL
        self.probe = probe
        self.open = open
    }

    var flow: FullDiskAccessGuide.Flow {
        #if DEBUG
        if let forced = Self.snapshotOverride { return forced.flow }
        #endif
        return liveFlow
    }

    var appLocation: FullDiskAccessGuide.AppLocation {
        #if DEBUG
        if let forced = Self.snapshotOverride { return forced.appLocation }
        #endif
        return liveAppLocation
    }

    /// Only the manual flow has steps to show.
    var showsSteps: Bool { stepsOpen && flow == .addManually }

    private var isSnapshot: Bool {
        #if DEBUG
        return Self.snapshotOverride != nil
        #else
        return false
        #endif
    }

    func refresh() {
        #if DEBUG
        if let forced = Self.snapshotOverride {
            status = forced.status
            showBanner = forced.status == .denied && !forced.bannerDismissed
            stepsOpen = forced.stepsOpen
            return
        }
        #endif
        let status = probe()
        self.status = status

        if status == .granted {
            defaults.removeObject(forKey: Self.bannerDismissedKey)
            defaults.removeObject(forKey: Self.stepsOpenKey)
            showBanner = false
            stepsOpen = false
            return
        }
        stepsOpen = defaults.bool(forKey: Self.stepsOpenKey)
        showBanner = status == .denied && !defaults.bool(forKey: Self.bannerDismissedKey)
    }

    /// Not Now also closes the steps, so a later card starts short.
    func dismissBanner() {
        showBanner = false
        stepsOpen = false
        guard !isSnapshot else { return }
        defaults.set(true, forKey: Self.bannerDismissedKey)
        defaults.removeObject(forKey: Self.stepsOpenKey)
    }

    func setStepsOpen(_ isOpen: Bool) {
        stepsOpen = isOpen
        guard !isSnapshot else { return }
        defaults.set(isOpen, forKey: Self.stepsOpenKey)
    }

    /// Opens the first link macOS accepts, and clears Not Now so the card returns when access is still off.
    func openSystemSettings() {
        guard !isSnapshot else { return }
        defaults.removeObject(forKey: Self.bannerDismissedKey)
        for url in FullDiskAccessGuide.settingsURLs(for: flow) where open(url) {
            return
        }
    }

    /// Selects the app in Finder, from where it can be dragged onto the open file dialog.
    func showAppInFinder() {
        guard !isSnapshot else { return }
        NSWorkspace.shared.activateFileViewerSelecting([appURL])
    }

    /// Snapshot FDA at scan finish so later grants can show "rescan needed"
    /// instead of a misleading clean-disk empty state.
    func snapshotStatusAfterScan() {
        statusAtLastScan = probe()
    }

    /// Empty-scan coaching style derived from live status vs. status at last scan.
    func emptyScanStyle() -> EmptyScanCoachingStyle {
        if status == .denied {
            return .likelyMissingFDA
        }
        if statusAtLastScan == .denied, status == .granted {
            // Permissions flipped after a zero-byte pre-FDA scan — do not claim disk is clean.
            return .permissionsUpdatedNeedsRescan
        }
        return .genuinelyEmpty
    }
}
