import Darwin
import Foundation

/// One `.app` bundle directly inside an applications folder, with what its Info.plist says right now.
struct InstalledAppCopy: Sendable {
    let url: URL
    /// Lowercased; nil when missing or blank.
    let bundleID: String?
    /// `CFBundleVersion`, as written.
    let buildVersion: String
    /// `CFBundleShortVersionString`, as written.
    let shortVersion: String
    /// Every minimum macOS the app names, as written; empty when it names none.
    let minimumSystemVersions: [String]
    private let executableName: String

    init(url: URL) {
        let plist = (try? Data(contentsOf: url.appending(path: "Contents/Info.plist")))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] } ?? [:]
        func text(_ key: String) -> String {
            ((plist[key] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let identifier = text("CFBundleIdentifier").lowercased()
        self.url = url
        bundleID = identifier.isEmpty ? nil : identifier
        buildVersion = text("CFBundleVersion")
        shortVersion = text("CFBundleShortVersionString")
        let perCPU = (plist["LSMinimumSystemVersionByArchitecture"] as? [String: Any] ?? [:]).values.map { $0 as? String ?? "" }
        minimumSystemVersions = plist["LSMinimumSystemVersion"] == nil ? perCPU : perCPU + [text("LSMinimumSystemVersion")]
        executableName = text("CFBundleExecutable")
    }

    /// Real, visible bundles only: a symlinked entry or folder would name an app that lives somewhere else.
    static func all(in applicationDirectories: [URL]) -> [InstalledAppCopy] {
        applicationDirectories.flatMap { directory -> [InstalledAppCopy] in
            let entries = DirectoryListing.contents(of: directory)?.entries ?? []
            return entries
                .filter { $0.kind == .directory && !$0.name.hasPrefix(".") && ScanPolicy.hasAppExtension($0.name) }
                .map { directory.appending(path: $0.name) }
                .filter { !ScanPolicy.hasSymbolicLinkComponent(atPath: $0.path) }
                .map(InstalledAppCopy.init(url:))
        }
    }

    /// The program Info.plist names is really there, so a half-copied bundle never stands in for a working app.
    var hasMainExecutable: Bool { mainExecutablePath != nil }

    var mainExecutablePath: String? {
        guard !executableName.isEmpty, !executableName.contains("/") else { return nil }
        let path = url.appending(path: "Contents/MacOS/\(executableName)").path
        guard !ScanPolicy.hasSymbolicLinkComponent(atPath: path),
              access(path, X_OK) == 0, ScanPolicy.isMachOExecutable(atPath: path) else { return nil }
        return path
    }

    /// Dot-separated numbers only; nil for anything else, e.g. a git hash or `2.0-beta`.
    static func numericVersion(_ text: String) -> [Int]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part in
            part.allSatisfy { $0.isASCII && $0.isNumber } ? Int(part) : nil
        }
        return numbers.count == parts.count ? numbers : nil
    }

    var hasReadableVersions: Bool {
        Self.numericVersion(buildVersion) != nil && Self.numericVersion(shortVersion) != nil
    }

    /// Both numbers must be lower: a build number alone can restart, differ per edition or never change.
    func isStrictlyOlder(than other: InstalledAppCopy) -> Bool {
        Self.isLower(buildVersion, than: other.buildVersion) && Self.isLower(shortVersion, than: other.shortVersion)
    }

    private static func isLower(_ lhs: String, than rhs: String) -> Bool {
        guard let own = numericVersion(lhs), let other = numericVersion(rhs) else { return false }
        return FileSystemUtils.compareVersionComponents(own, other) == .orderedAscending
    }
}
