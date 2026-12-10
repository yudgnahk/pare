import Foundation

/// Android emulator devices (`<name>.avd` folders), one finding each. Explain-only: Device Manager
/// or `avdmanager` also drops the matching `<name>.ini`, which a Finder delete would leave dangling.
public struct AndroidEmulatorImagesRule: ScanRule {
    public let id = "android-emulator-images"
    public let title = "Android Emulator Devices"
    public let reason = "Android emulator device"
    public let category: ScanCategory = .diagnostics
    public let riskLevel: RiskLevel = .advanced
    public let confidence: Double = 0.9

    /// Smaller AVD folders are a fresh or never-booted device, not worth a line.
    public static let defaultMinimumReportedBytes: Int64 = 512 * 1024 * 1024

    static let avdFolderExtension = ".avd"
    static let configFileName = "config.ini"
    static let diskExtensions = [".img", ".qcow2"]

    private let environment: [String: String]
    private let minimumReportedBytes: Int64

    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        minimumReportedBytes: Int64 = defaultMinimumReportedBytes
    ) {
        self.environment = environment
        self.minimumReportedBytes = minimumReportedBytes
    }

    public func targetDirectories(environment: ScanEnvironment) -> [URL] { [] }
    public func include(fileURL: URL, resourceValues: URLResourceValues) -> Bool { false }

    public func customScan(environment scanEnvironment: ScanEnvironment) async -> [ScanFinding]? {
        let roots = AndroidAVDRoots.resolve(environment: environment, home: scanEnvironment.homeDirectory)
        return roots.flatMap(Self.candidates(in:)).compactMap { finding(for: $0, sizeIndex: scanEnvironment.sizeIndex) }
    }

    private func finding(for candidate: AndroidAVDCandidate, sizeIndex: DirectorySizeIndex) -> ScanFinding? {
        let size = sizeIndex.directorySizeResult(url: candidate.folder)
        guard size.bytes >= minimumReportedBytes || !size.isComplete else { return nil }
        let headline = "Android emulator \"\(candidate.name)\""
        let action = "Delete it in Android Studio's Device Manager, or run `avdmanager delete avd -n \(candidate.name)`"
        return ScanFinding(
            category: category,
            riskLevel: riskLevel,
            reason: "\(headline) — \(action)",
            path: candidate.folder.path,
            sizeBytes: size.bytes,
            lastUsed: candidate.lastWritten,
            confidence: confidence,
            annotations: [.explainOnly(action: action)],
            isSizeComplete: size.isComplete
        )
    }

    // MARK: - Detection

    static func candidates(in root: URL) -> [AndroidAVDCandidate] {
        VMDiskFiles.childFolders(of: root).compactMap { folder in
            guard let name = avdName(folder.lastPathComponent) else { return nil }
            let configs = VMDiskFiles.regularFiles(in: folder, named: [configFileName])
            guard let config = configs.first else { return nil }
            let disks = VMDiskFiles.regularFiles(in: folder) { file in
                let lower = file.lowercased()
                return diskExtensions.contains { lower.hasSuffix($0) }
            }
            let newestDisk = disks.compactMap(\.modified).max()
            return AndroidAVDCandidate(folder: folder, name: name, lastWritten: newestDisk ?? config.modified)
        }
    }

    /// The device name from a `<name>.avd` folder name; nil for anything else.
    static func avdName(_ folderName: String) -> String? {
        guard folderName.lowercased().hasSuffix(avdFolderExtension) else { return nil }
        let stem = String(folderName.dropLast(avdFolderExtension.count))
        return stem.isEmpty ? nil : stem
    }
}

/// An AVD folder holding `config.ini`; the name is display-only, never executed.
struct AndroidAVDCandidate {
    let folder: URL
    let name: String
    let lastWritten: Date?
}
