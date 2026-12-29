import Foundation

/// The apps of a cask that are open now: `brew uninstall` deletes an app for good whether it runs or not.
public struct CaskOpenApps: Sendable, Equatable {
    /// Homebrew does not quit these; only the user can.
    public let leftOpen: [String]
    /// Homebrew quits or signals these before it deletes them.
    public let quitByHomebrew: [String]

    /// `executables` adds the apps the session's list misses.
    public init(cask: BrewCask, apps: [RunningApp], executables: [String] = []) {
        let listed = apps.compactMap { app in app.bundleURL.map { (path: $0.path, app: Optional(app)) } }
        let open = (listed + executables.compactMap(Self.bundle(ofMainExecutable:)).map { (path: $0, app: nil) })
            .filter { Self.belongs($0.path, to: cask) }
        let closed = Set(open.filter { $0.app.map { cask.appToQuit(among: [$0]) != nil } ?? false }.map { Self.name($0.path) })
        quitByHomebrew = closed.sorted()
        leftOpen = Set(open.map { Self.name($0.path) }).subtracting(closed).sorted()
    }

    /// Without paths from Homebrew only the name can match.
    private static func belongs(_ bundlePath: String, to cask: BrewCask) -> Bool {
        guard cask.installedAppPaths.isEmpty else {
            let physical = ScanPolicy.physicalAppPath(bundlePath)
            return cask.installedAppPaths.contains { ScanPolicy.physicalAppPath($0).caseInsensitiveCompare(physical) == .orderedSame }
        }
        let name = (bundlePath as NSString).lastPathComponent
        return cask.installedAppNames.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// `X.app` for `X.app/Contents/MacOS/X`; nil for a helper or a tool deeper in the bundle, which is not the app.
    private static func bundle(ofMainExecutable path: String) -> String? {
        let parts = (path as NSString).pathComponents
        guard parts.count > 4, parts.suffix(3).prefix(2) == ["Contents", "MacOS"] else { return nil }
        return NSString.path(withComponents: Array(parts.dropLast(3)))
    }

    private static func name(_ bundlePath: String) -> String {
        ((bundlePath as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}
