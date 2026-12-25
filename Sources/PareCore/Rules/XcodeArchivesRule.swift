import Foundation

/// Reports each `.xcarchive` as one item. Folders are listed directly, because a file walk skips packages.
public struct XcodeArchivesRule: ScanRule {
    public let id = "xcode-archives"
    public let title = "Xcode Archives"
    public let reason = ScanPolicy.xcodeArchiveNote
    public let category: ScanCategory = .developerBuildArtifacts
    public let riskLevel: RiskLevel = .review
    public let confidence: Double = 0.9

    public init() {}

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScanResult(environment: ScanEnvironment) async throws -> ScanRuleResult? {
        let home = environment.homeDirectory
        let root = home.appending(path: ScanPolicy.xcodeArchivesPath)
        guard FileManager.default.fileExists(atPath: root.path), !ScanPolicy.hasSymbolicLinkComponent(atPath: root.path) else {
            return ScanRuleResult(findings: [])
        }
        let listing = Self.archives(in: root, home: home)
        let findings = listing.archives.flatMap { archive in
            let isOfferable = ScanPolicy.isOfferableXcodeFolder(archive, home: home)
            return ScanFindingBuilder.directoryFindings(
                at: archive, category: category, riskLevel: isOfferable ? riskLevel : .advanced,
                reason: isOfferable ? reason : ScanPolicy.refusedXcodeFolderReason,
                confidence: confidence, sizeIndex: environment.sizeIndex
            )
        }
        return ScanRuleResult(
            findings: findings, incompleteMessage: listing.isComplete ? nil : "Couldn't read all of Xcode's Archives folder.")
    }

    private static func archives(in root: URL, home: URL) -> (archives: [URL], isComplete: Bool) {
        var archives: [URL] = []
        var isComplete = true
        var pending = [(folder: root, depth: 1)]
        while let (folder, depth) = pending.popLast() {
            guard let listing = DirectoryListing.contents(of: folder) else {
                isComplete = false
                continue
            }
            for entry in listing.entries where entry.kind == .directory {
                let child = folder.appending(path: entry.name)
                if ScanPolicy.isXcodeArchive(child, home: home) {
                    archives.append(child)
                } else if depth < ScanPolicy.xcodeArchiveMaxDepth {
                    pending.append((child, depth + 1))
                }
            }
        }
        return (archives.sorted { $0.path < $1.path }, isComplete)
    }
}
