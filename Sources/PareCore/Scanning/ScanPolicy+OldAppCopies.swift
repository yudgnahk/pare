import Foundation

// MARK: - Old app copies (the same app installed twice)

/// Why an installed `.app` stays, although a newer copy may exist.
public enum OldAppCopyRefusal: Sendable, Equatable {
    case notAnInstalledApp
    case noBundleID
    case appleApp
    case versionUnreadable
    case noNewerCopy
    case newerCopyIsPreview
    case newerCopyCannotRun
    case newerCopyNotIntact
    case processListUnavailable
    case running
    case linkedCommand
    case commandLinksUnreadable

    public var reason: String {
        switch self {
        case .notAnInstalledApp: return "not a real app directly inside an Applications folder"
        case .noBundleID: return "the app has no ID to match a newer copy"
        case .appleApp: return "Apple app, often kept in several versions on purpose"
        case .versionUnreadable: return "its version numbers can't be compared"
        case .noNewerCopy: return "no complete copy is newer by both version numbers"
        case .newerCopyIsPreview: return "the newer copy is a beta or preview"
        case .newerCopyCannotRun: return "the newer copy may not run on this Mac"
        case .newerCopyNotIntact: return "the newer copy's signature could not be confirmed"
        case .processListUnavailable: return "running programs could not be listed"
        case .running: return "the app is running"
        case .linkedCommand: return "a command or launch agent uses this copy"
        case .commandLinksUnreadable: return "command folders or launch agents could not be read"
        }
    }
}

extension ScanPolicy {

    static func hasAppExtension(_ name: String) -> Bool {
        (name as NSString).pathExtension.lowercased() == "app"
    }

    /// True for any `.app` name directly inside one of `applicationDirectories`, whatever is really there.
    public static func isApplicationDirectoryEntry(_ url: URL, applicationDirectories: [URL]) -> Bool {
        let parent = canonicalPathKey(url.deletingLastPathComponent().path)
        return hasAppExtension(url.lastPathComponent)
            && applicationDirectories.contains { canonicalPathKey($0.path) == parent }
    }

    /// Why the app at `url` must stay, or nil when a strictly newer, intact copy that runs on this Mac is installed
    /// right now and nothing uses this one. Reads everything from disk again; anything unknown refuses.
    public static func oldAppCopyRefusal(
        _ url: URL,
        applicationDirectories: [URL],
        runningExecutables: [String]?,
        customRoots: [URL] = GoCacheLocations.shared.resolvedRoots,
        newerCopyCheck: NewerAppCopyCheck = .system,
        commandLinks: CommandLinkSources = .current()
    ) async -> OldAppCopyRefusal? {
        let copies = InstalledAppCopy.all(in: applicationDirectories)
        // Exact case: on a case-sensitive volume `Foo.app` and `foo.app` are two apps.
        let path = canonicalPathURL(url).path
        guard !isNeverCleanPath(url, customRoots: customRoots),
              let own = copies.first(where: { canonicalPathURL($0.url).path == path }) else { return .notAnInstalledApp }
        guard let bundleID = own.bundleID else { return .noBundleID }
        guard !isAppleBundleID(bundleID) else { return .appleApp }
        guard own.hasReadableVersions else { return .versionUnreadable }
        let higher = copies.filter {
            $0.bundleID == bundleID && own.isStrictlyOlder(than: $0) && $0.hasMainExecutable
        }
        guard !higher.isEmpty else { return .noNewerCopy }
        let newer = isPreviewAppName(url) ? higher : higher.filter { !isPreviewAppName($0.url) }
        guard !newer.isEmpty else { return .newerCopyIsPreview }
        guard let runningExecutables else { return .processListUnavailable }
        guard !isExecutedFrom(url, runningExecutables: runningExecutables),
              !isRunningTranslocated(url, runningExecutables: runningExecutables) else { return .running }
        guard let targets = commandLinks.targets() else { return .commandLinksUnreadable }
        guard !targets.pointInto(url) else { return .linkedCommand }
        // Last, because the signature check is the only slow one.
        return await newerCopyCheck.refusal(forAnyOf: newer)
    }

    /// `Foo Beta.app` or `Foo-rc2.app`: installed beside the stable app, not instead of it.
    private static func isPreviewAppName(_ url: URL) -> Bool {
        url.deletingPathExtension().lastPathComponent.lowercased()
            .split { !$0.isLetter }
            .contains { previewAppNameWords.contains(String($0)) }
    }

    private static let previewAppNameWords: Set<String> = [
        "alpha", "beta", "canary", "dev", "developer", "eap", "insiders", "nightly", "preview", "rc",
    ]

    private static func isAppleBundleID(_ lowercasedID: String) -> Bool {
        lowercasedID == "com.apple" || lowercasedID.hasPrefix("com.apple.")
    }

    /// macOS runs a quarantined app from a random read-only path that keeps only the bundle's name.
    private static func isRunningTranslocated(_ url: URL, runningExecutables: [String]) -> Bool {
        let bundle = "/" + url.lastPathComponent.lowercased() + "/"
        return runningExecutables.contains {
            let path = $0.lowercased()
            return path.contains("/apptranslocation/") && path.contains(bundle)
        }
    }
}
