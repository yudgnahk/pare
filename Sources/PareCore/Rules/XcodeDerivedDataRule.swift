import Foundation

/// Reports each project folder and shared cache in DerivedData as one item, so a clean never leaves half a project.
public struct XcodeDerivedDataRule: ScanRule {
    public let id = "xcode-derived-data"
    public let title = "Xcode DerivedData"
    public let reason = "Xcode build artefacts (regenerated on next build)"
    public let category: ScanCategory = .developerBuildArtifacts
    public let riskLevel: RiskLevel = .safe
    public let confidence: Double = 0.98

    public init() {}

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScanResult(environment: ScanEnvironment) async throws -> ScanRuleResult? {
        let root = environment.homeDirectory.appending(path: ScanPolicy.xcodeDerivedDataPath)
        guard FileManager.default.fileExists(atPath: root.path), !ScanPolicy.hasSymbolicLinkComponent(atPath: root.path) else {
            return ScanRuleResult(findings: [])
        }
        guard let listing = DirectoryListing.contents(of: root) else {
            return ScanRuleResult(findings: [], incompleteMessage: "Couldn't read Xcode's DerivedData folder.")
        }
        let folders = listing.entries.filter { $0.kind == .directory }.map(\.name).sorted()
            .map { root.appending(path: $0) }
        return ScanRuleResult(findings: folders.flatMap { findings(for: $0, environment: environment) })
    }

    private func findings(for folder: URL, environment: ScanEnvironment) -> [ScanFinding] {
        let kind = ScanPolicy.DerivedDataFolder(folderName: folder.lastPathComponent)
        let isOfferable = ScanPolicy.isOfferableXcodeFolder(folder, home: environment.homeDirectory)
        return ScanFindingBuilder.directoryFindings(
            at: folder,
            category: category,
            riskLevel: !isOfferable ? .advanced : kind == .unknown ? .review : riskLevel,
            reason: isOfferable ? Self.reason(for: kind) : ScanPolicy.refusedXcodeFolderReason,
            confidence: confidence,
            sizeIndex: environment.sizeIndex
        )
    }

    private static func reason(for kind: ScanPolicy.DerivedDataFolder) -> String {
        switch kind {
        case .project(let name): return "Xcode build files of \(name) (rebuilt on next build)"
        case .sharedCache: return "Xcode cache shared by all projects (rebuilt on next build)"
        case .unknown: return ScanPolicy.unknownDerivedDataNote
        }
    }
}
