import Foundation

/// Lima, Colima and minikube VM disk images, one finding per VM or data disk. Explain-only:
/// only the owning tool can drop a disk without breaking its VM, so Pare never deletes them.
public struct VMDiskImagesRule: ScanRule {
    public let id = "vm-disk-images"
    public let title = "Virtual Machine Disks"
    public let reason = "Virtual machine disk"
    public let category: ScanCategory = .diagnostics
    public let riskLevel: RiskLevel = .advanced
    public let confidence: Double = 0.9

    /// Smaller VM folders are a fresh or empty VM, not worth a line.
    public static let defaultMinimumReportedBytes: Int64 = 512 * 1024 * 1024

    static let limaDiskFileNames = ["diffdisk", "basedisk"]
    static let limaDataDiskFileName = "datadisk"
    static let limaSharedDisksFolderName = "_disks"
    static let minikubeDiskExtensions: Set<String> = ["rawdisk", "qcow2", "img", "raw", "vmdk"]
    static let minikubeDefaultProfile = "minikube"
    static let colimaDefaultProfile = "colima"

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
        let roots = VMDiskRoots.resolve(environment: environment, home: scanEnvironment.homeDirectory)
        let candidates = roots.lima.flatMap(Self.limaCandidates(in:))
            + roots.minikube.flatMap(Self.minikubeCandidates(in:))
        return candidates.compactMap { finding(for: $0, sizeIndex: scanEnvironment.sizeIndex) }
    }

    private func finding(for candidate: VMDiskCandidate, sizeIndex: DirectorySizeIndex) -> ScanFinding? {
        let size = sizeIndex.directorySizeResult(url: candidate.folder)
        guard size.bytes >= minimumReportedBytes || !size.isComplete else { return nil }
        return ScanFinding(
            category: category,
            riskLevel: riskLevel,
            reason: "\(candidate.headline) — \(candidate.action)",
            path: candidate.folder.path,
            sizeBytes: size.bytes,
            lastUsed: candidate.lastWritten,
            confidence: confidence,
            annotations: [.explainOnly(action: candidate.action)],
            isSizeComplete: size.isComplete
        )
    }

    // MARK: - Detection

    static func limaCandidates(in root: VMDiskRoots.LimaRoot) -> [VMDiskCandidate] {
        VMDiskFiles.childFolders(of: root.url).flatMap { folder -> [VMDiskCandidate] in
            let name = folder.lastPathComponent
            if name == limaSharedDisksFolderName {
                return VMDiskFiles.childFolders(of: folder).compactMap { sharedDiskCandidate($0, root: root) }
            }
            guard !name.hasPrefix("_"), !name.hasPrefix(".") else { return [] }
            let disks = VMDiskFiles.regularFiles(in: folder, named: limaDiskFileNames)
            guard !disks.isEmpty else { return [] }
            let copy = isColima(name: name, root: root) ? colimaInstanceCopy(name: name) : limaInstanceCopy(name: name)
            return [VMDiskCandidate(folder: folder, disks: disks, headline: copy.headline, action: copy.action)]
        }
    }

    static func minikubeCandidates(in root: URL) -> [VMDiskCandidate] {
        VMDiskFiles.childFolders(of: root.appending(path: "machines")).compactMap { folder in
            let disks = VMDiskFiles.regularFiles(in: folder) {
                minikubeDiskExtensions.contains(URL(fileURLWithPath: $0).pathExtension.lowercased())
            }
            guard !disks.isEmpty else { return nil }
            let profile = folder.lastPathComponent
            let command = profile == minikubeDefaultProfile ? "minikube delete" : "minikube delete -p \(profile)"
            return VMDiskCandidate(
                folder: folder, disks: disks,
                headline: "minikube cluster \"\(profile)\" disk",
                action: "Run `\(command)`"
            )
        }
    }

    private static func sharedDiskCandidate(_ folder: URL, root: VMDiskRoots.LimaRoot) -> VMDiskCandidate? {
        let disks = VMDiskFiles.regularFiles(in: folder, named: [limaDataDiskFileName])
        guard !disks.isEmpty else { return nil }
        let name = folder.lastPathComponent
        if isColima(name: name, root: root) {
            return VMDiskCandidate(
                folder: folder, disks: disks,
                headline: "Colima container data disk",
                action: "Holds Colima's containers and volumes; remove them with Colima, never in Finder"
            )
        }
        return VMDiskCandidate(
            folder: folder, disks: disks,
            headline: "Lima data disk \"\(name)\"",
            action: "Run `limactl disk delete \(name)` if no VM uses it"
        )
    }

    /// Colima keeps its VMs in its own Lima home; older releases used `~/.lima/colima[-<profile>]`.
    private static func isColima(name: String, root: VMDiskRoots.LimaRoot) -> Bool {
        root.isColima || name == colimaDefaultProfile || name.hasPrefix(colimaDefaultProfile + "-")
    }

    private static func limaInstanceCopy(name: String) -> (headline: String, action: String) {
        ("Lima VM \"\(name)\" disk", "Run `limactl delete \(name)` if you no longer need this VM")
    }

    private static func colimaInstanceCopy(name: String) -> (headline: String, action: String) {
        let prefix = colimaDefaultProfile + "-"
        let profile: String? = name == colimaDefaultProfile
            ? nil
            : (name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : name)
        guard let profile, !profile.isEmpty else {
            return ("Colima VM disk", "Run `colima delete` if you no longer need it")
        }
        return ("Colima VM \"\(profile)\" disk", "Run `colima delete -p \(profile)` if you no longer need it")
    }
}

/// A VM folder holding at least one disk image; names in the copy are display-only, never executed.
struct VMDiskCandidate {
    let folder: URL
    let disks: [VMDiskFiles.DiskFile]
    let headline: String
    let action: String

    var lastWritten: Date? { disks.compactMap(\.modified).max() }
}
