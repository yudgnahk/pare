import Foundation

/// What the Full Disk Access card says and opens on each macOS version.
public enum FullDiskAccessGuide {
    public enum Flow: Sendable, Equatable {
        /// macOS lists Pare by itself and the deep link opens the list.
        case listed
        /// The user adds Pare with + and picks Bypass System Protections.
        case addManually
    }

    /// Where the running app sits, for the step that picks it in the file dialog.
    public enum AppLocation: Sendable, Equatable {
        case applications
        /// A folder as shown to the user, home shortened to `~`.
        case folder(String)
        /// macOS runs a quarantined app from a random read-only copy, which no dialog can pick.
        case unknown
    }

    /// First macOS whose Full Disk Access list no longer adds apps by itself.
    public static let manualFlowSince = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)

    public static let title = "Full Disk Access is off"
    public static let reason = "Scans work without it, but miss some browser data, backups and other apps' files."
    public static let chooseFoldersNote = "Choose Folders gives Pare only the folders you pick."
    public static let busyHelp = "Wait for the clean to finish. macOS quits Pare at the last step."
    public static let showStepsTitle = "Show Steps"
    public static let hideStepsTitle = "Hide Steps"
    public static let notNowTitle = "Not Now"
    public static let showInFinderTitle = "Show Pare in Finder"

    private static let allFilesAnchor = "?Privacy_AllFiles"
    private static let privacyPane = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
    private static let legacyPane = "x-apple.systempreferences:com.apple.preference.security"
    private static let translocationComponent = "AppTranslocation"

    /// An unknown newer macOS gets the manual flow.
    public static func flow(for version: OperatingSystemVersion) -> Flow {
        let since = manualFlowSince
        let current = (version.majorVersion, version.minorVersion, version.patchVersion)
        return current >= (since.majorVersion, since.minorVersion, since.patchVersion) ? .addManually : .listed
    }

    /// The sentence after `reason` while the steps are closed.
    public static func guideLine(for flow: Flow) -> String {
        switch flow {
        case .listed: return "Turn on Pare in the list, then reopen it."
        case .addManually: return "macOS 27.3 needs five steps."
        }
    }

    /// Names the place the link really lands in.
    public static func openButtonTitle(for flow: Flow) -> String {
        switch flow {
        case .listed: return "Open Full Disk Access"
        case .addManually: return "Open Privacy & Security"
        }
    }

    /// The five steps of the manual flow.
    public static func steps(appFolder: AppLocation) -> [String] {
        [
            "Open Privacy & Security, then Full Disk Access.",
            "Click +, then choose \(appPlace(appFolder)).",
            "Click Bypass System Protections, not Choose Folders. Click OK for each of the three warnings.",
            "Click Turn On Full Disk Access, enter your password, click Modify Settings.",
            "Click Quit Now, then open Pare again.",
        ]
    }

    /// What VoiceOver reads for one step.
    public static func accessibilityLabel(step index: Int, of steps: [String]) -> String {
        "Step \(index + 1) of \(steps.count): \(steps[index])"
    }

    /// The list link comes first, so a repaired link lands one click further.
    public static func settingsURLs(for flow: Flow) -> [URL] {
        let strings: [String]
        switch flow {
        case .listed: strings = [privacyPane + allFilesAnchor, legacyPane + allFilesAnchor]
        case .addManually: strings = [privacyPane + allFilesAnchor, privacyPane, legacyPane + allFilesAnchor]
        }
        return strings.compactMap(URL.init(string:))
    }

    public static func location(
        ofApp bundleURL: URL,
        applicationFolders: [URL] = ScanEnvironment.defaultSystemApplicationDirectories,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> AppLocation {
        let folder = bundleURL.standardizedFileURL.deletingLastPathComponent()
        if folder.pathComponents.contains(translocationComponent) { return .unknown }
        if applicationFolders.contains(where: { $0.standardizedFileURL.path == folder.path }) { return .applications }
        let homePath = home.standardizedFileURL.path
        if folder.path == homePath { return .folder("~") }
        if folder.path.hasPrefix(homePath + "/") { return .folder("~" + folder.path.dropFirst(homePath.count)) }
        return .folder(folder.path)
    }

    private static func appPlace(_ location: AppLocation) -> String {
        switch location {
        case .applications: return "Pare in Applications"
        case .folder(let folder): return "Pare (in \(folder))"
        case .unknown: return "Pare"
        }
    }
}
