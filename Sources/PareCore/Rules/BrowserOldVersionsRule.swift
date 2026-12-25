import Foundation

/// Chromium browsers keep the previous version inside the app until they are relaunched after an update.
/// Explain-only: the files are inside a signed app bundle, and a relaunch removes them.
public struct BrowserOldVersionsRule: ScanRule {
    public let id = "browser-old-versions"
    public let title = "Browser Updates Waiting"
    public let reason = "Old browser version kept until relaunch"
    public let category: ScanCategory = .diagnostics
    public let riskLevel: RiskLevel = .advanced
    public let confidence: Double = 0.9

    public static let defaultMinimumBytes: Int64 = 100 * 1024 * 1024
    static let browsers: [(app: String, framework: String, bundleID: String, shortName: String)] = [
        ("Google Chrome", "Google Chrome Framework", "com.google.Chrome", "Chrome"),
        ("Google Chrome Beta", "Google Chrome Framework", "com.google.Chrome.beta", "Chrome Beta"),
        ("Microsoft Edge", "Microsoft Edge Framework", "com.microsoft.edgemac", "Edge"),
        ("Brave Browser", "Brave Browser Framework", "com.brave.Browser", "Brave"),
    ]

    public static func action(for app: String) -> String { "Quit and reopen \(app) to finish its update" }

    private let minimumBytes: Int64

    public init(minimumBytes: Int64 = defaultMinimumBytes) {
        self.minimumBytes = minimumBytes
    }

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScan(environment: ScanEnvironment) async -> [ScanFinding]? {
        let roots = environment.systemApplicationDirectories + [environment.homeDirectory.appending(path: "Applications")]
        return roots.flatMap { root in
            Self.browsers.compactMap { browser -> ScanFinding? in
                let versions = root.appending(path: "\(browser.app).app/Contents/Frameworks/\(browser.framework).framework/Versions")
                let old = Self.oldVersions(in: versions)
                guard !old.isEmpty else { return nil }
                let sizes = old.map { environment.sizeIndex.directorySizeResult(url: $0) }
                let bytes = sizes.reduce(0) { $0 + $1.bytes }
                guard bytes >= minimumBytes else { return nil }
                let action = Self.action(for: browser.app)
                let names = old.map(\.lastPathComponent).joined(separator: ", ")
                return ScanFinding(
                    category: category,
                    riskLevel: riskLevel,
                    reason: "\(browser.app) still holds version \(names) — \(action)",
                    path: versions.path,
                    sizeBytes: bytes,
                    lastUsed: nil,
                    confidence: confidence,
                    annotations: [
                        .explainOnly(action: action),
                        .noteAction(.openApp(bundleID: browser.bundleID, name: browser.shortName)),
                        .brief(DiagnosticBrief(
                            kind: .browserOldVersions, title: "Reopen \(browser.shortName) to finish its update",
                            fact: DiagnosticBrief.sizeFact(bytes: bytes, isComplete: sizes.allSatisfy(\.isComplete))
                        )),
                    ],
                    isSizeComplete: sizes.allSatisfy(\.isComplete)
                )
            }
        }
    }

    /// Version folders other than `Current` and the one it points to; nothing when `Current` can't be read.
    static func oldVersions(in versions: URL) -> [URL] {
        guard let current = try? FileManager.default.destinationOfSymbolicLink(
            atPath: versions.appending(path: "Current").path
        ) else { return [] }
        let live = URL(fileURLWithPath: current).lastPathComponent
        let children = (try? FileManager.default.contentsOfDirectory(
            at: versions, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]
        )) ?? []
        return children.filter { child in
            let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values?.isDirectory == true && values?.isSymbolicLink != true
                && child.lastPathComponent != "Current" && child.lastPathComponent != live
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
