import Foundation
@testable import PareCore

/// Invented apps and system files in a temp folder, for the advisor and the uninstaller finder.
struct SystemFilesFixture {
    let root: URL

    var applications: URL { root.appendingPathComponent("Applications") }
    var library: URL { root.appendingPathComponent("system-library") }

    init() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("SystemFiles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    func writePlist(_ plist: [String: Any], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: url)
    }

    func writeFile(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
    }

    /// A bundle with an Info.plist; `folder` is relative to the applications folder.
    func makeApp(_ name: String, bundleID: String?, helpers: [String] = [], folder: String = "") throws -> InstalledApp {
        let url = applications.appendingPathComponent(folder).appendingPathComponent("\(name).app")
        var info: [String: Any] = ["CFBundleName": name]
        if let bundleID { info["CFBundleIdentifier"] = bundleID }
        if !helpers.isEmpty {
            info["SMPrivilegedExecutables"] = Dictionary(uniqueKeysWithValues: helpers.map { ($0, "identifier \($0)") })
        }
        try writePlist(info, to: url.appendingPathComponent("Contents/Info.plist"))
        return InstalledApp(
            name: name, bundleID: bundleID, version: "1.0", buildVersion: "1", path: url.path, sizeBytes: 1,
            installDate: nil, lastUsed: nil, isMAS: false, isSystemApp: false
        )
    }

    /// A program file inside `app`, returned as its path.
    func makeProgram(in app: InstalledApp, _ relative: String = "Contents/MacOS/daemon") throws -> String {
        let url = URL(fileURLWithPath: app.path).appendingPathComponent(relative)
        try writeFile(url)
        return url.path
    }

    func systemLeftover(_ url: URL, _ category: AppLeftoverCategory) -> AppLeftover {
        AppLeftover(path: url.path, sizeBytes: 1, category: category, reportOnlyReason: AppUninstaller.systemLaunchItemReason)
    }

    /// A launch daemon plist in the stand-in for `/Library/LaunchDaemons`.
    func makeDaemon(_ fileName: String, _ plist: [String: Any]) throws -> AppLeftover {
        let url = library.appendingPathComponent("LaunchDaemons/\(fileName)")
        try writePlist(plist, to: url)
        return systemLeftover(url, .launchDaemons)
    }

    func makeHelper(_ name: String) throws -> AppLeftover {
        let url = library.appendingPathComponent("PrivilegedHelperTools/\(name)")
        try writeFile(url)
        return systemLeftover(url, .privilegedHelpers)
    }
}
