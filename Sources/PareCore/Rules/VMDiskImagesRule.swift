import Foundation

/// Lima, Colima, minikube and Podman VM disks plus Parallels/UTM/VMware Fusion bundles, one finding per VM. Explain-only:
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
            + podmanCandidates(home: scanEnvironment.homeDirectory)
            + Self.desktopBundleCandidates(home: scanEnvironment.homeDirectory)
        return candidates.compactMap { finding(for: $0, sizeIndex: scanEnvironment.sizeIndex) }
    }

    private func podmanCandidates(home: URL) -> [VMDiskCandidate] {
        let roots = PodmanMachineRoots.resolve(environment: environment, home: home)
        return Self.podmanCandidates(dataRoots: roots.data, configRoots: roots.config)
    }

    private func finding(for candidate: VMDiskCandidate, sizeIndex: DirectorySizeIndex) -> ScanFinding? {
        let size = candidate.isFile
            ? DirectorySizeResult(bytes: FileSystemUtils.fileSize(url: candidate.folder), isComplete: true)
            : sizeIndex.directorySizeResult(url: candidate.folder)
        guard size.bytes >= minimumReportedBytes || !size.isComplete else { return nil }
        return ScanFinding(
            category: category,
            riskLevel: riskLevel,
            reason: "\(candidate.headline) — \(candidate.action)",
            path: candidate.folder.path,
            sizeBytes: size.bytes,
            lastUsed: candidate.lastWritten,
            confidence: confidence,
            annotations: [.explainOnly(action: candidate.action)] + (candidate.button.map { [.noteAction($0)] } ?? []) + [
                .brief(DiagnosticBrief(
                    kind: .vmDiskImages, title: candidate.title,
                    fact: DiagnosticBrief.sizeFact(bytes: size.bytes, isComplete: size.isComplete), secondLine: candidate.secondLine
                )),
            ],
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
            return [VMDiskCandidate(
                folder: folder, disks: disks, headline: copy.headline, action: copy.action,
                title: copy.title, button: copy.command.map(DiagnosticAction.copyCommand)
            )]
        }
    }

    static func minikubeCandidates(in root: URL) -> [VMDiskCandidate] {
        VMDiskFiles.childFolders(of: root.appending(path: "machines")).compactMap { folder in
            let disks = VMDiskFiles.regularFiles(in: folder) {
                minikubeDiskExtensions.contains(URL(fileURLWithPath: $0).pathExtension.lowercased())
            }
            guard !disks.isEmpty else { return nil }
            let copy = minikubeCopy(machine: folder.lastPathComponent, root: root)
            return VMDiskCandidate(
                folder: folder, disks: disks, headline: copy.headline, action: copy.action,
                title: copy.title, button: copy.command.map(DiagnosticAction.copyCommand)
            )
        }
    }

    /// Extra nodes of a multi-node cluster live in `machines/<profile>-mNN`, which is not a profile.
    static func minikubeCopy(machine: String, root: URL) -> VMDiskCopy {
        func isProfile(_ name: String) -> Bool {
            VMDiskFiles.isRealFolder(root.appending(path: "profiles").appending(path: name))
        }
        if !isProfile(machine), let node = minikubeNode(machine), isProfile(node.profile) {
            return VMDiskCopy(
                headline: "minikube cluster \"\(node.profile)\" node \(node.node) disk",
                action: "Run `minikube node delete \(node.node) -p \(node.profile)`",
                title: "minikube \"\(node.profile)\" node \(node.node)",
                command: DiagnosticCommand.make("minikube node delete \(node.node) -p", name: node.profile)
            )
        }
        let command = machine == minikubeDefaultProfile ? "minikube delete" : "minikube delete -p \(machine)"
        return VMDiskCopy(
            headline: "minikube cluster \"\(machine)\" disk", action: "Run `\(command)`", title: "minikube cluster \"\(machine)\"",
            command: DiagnosticCommand.make("minikube delete -p", name: machine).map { _ in command }
        )
    }

    private static func minikubeNode(_ machine: String) -> (profile: String, node: String)? {
        guard let dash = machine.lastIndex(of: "-") else { return nil }
        let profile = machine[..<dash]
        let node = machine[machine.index(after: dash)...]
        let digits = node.dropFirst()
        guard !profile.isEmpty, node.first == "m", digits.count >= 2,
              digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return (String(profile), String(node))
    }

    private static func sharedDiskCandidate(_ folder: URL, root: VMDiskRoots.LimaRoot) -> VMDiskCandidate? {
        let disks = VMDiskFiles.regularFiles(in: folder, named: [limaDataDiskFileName])
        guard !disks.isEmpty else { return nil }
        let name = folder.lastPathComponent
        if isColima(name: name, root: root) {
            return VMDiskCandidate(
                folder: folder, disks: disks,
                headline: "Colima container data disk",
                action: "Holds Colima's containers and volumes; remove them with Colima, never in Finder",
                title: "Colima container data", secondLine: "Remove containers with Colima, never in Finder."
            )
        }
        return VMDiskCandidate(
            folder: folder, disks: disks,
            headline: "Lima data disk \"\(name)\"",
            action: "Run `limactl disk delete \(name)` if no VM uses it",
            title: "Lima data disk \"\(name)\"",
            button: DiagnosticCommand.make("limactl disk delete", name: name).map(DiagnosticAction.copyCommand)
        )
    }

    /// Colima keeps its VMs in its own Lima home; older releases used `~/.lima/colima[-<profile>]`.
    private static func isColima(name: String, root: VMDiskRoots.LimaRoot) -> Bool {
        root.isColima || name == colimaDefaultProfile || name.hasPrefix(colimaDefaultProfile + "-")
    }

    private static func limaInstanceCopy(name: String) -> VMDiskCopy {
        VMDiskCopy(
            headline: "Lima VM \"\(name)\" disk", action: "Run `limactl delete \(name)` if you no longer need this VM",
            title: "Lima VM \"\(name)\"", command: DiagnosticCommand.make("limactl delete", name: name)
        )
    }

    private static func colimaInstanceCopy(name: String) -> VMDiskCopy {
        let prefix = colimaDefaultProfile + "-"
        let profile: String? = name == colimaDefaultProfile
            ? nil
            : (name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : name)
        guard let profile, !profile.isEmpty else {
            return VMDiskCopy(
                headline: "Colima VM disk", action: "Run `colima delete` if you no longer need it",
                title: "Colima VM", command: "colima delete"
            )
        }
        return VMDiskCopy(
            headline: "Colima VM \"\(profile)\" disk", action: "Run `colima delete -p \(profile)` if you no longer need it",
            title: "Colima VM \"\(profile)\"", command: DiagnosticCommand.make("colima delete -p", name: profile)
        )
    }
}

/// The texts of one VM disk; `command` is nil when a name in it is not safe to paste into a shell.
struct VMDiskCopy {
    let headline: String
    let action: String
    let title: String
    let command: String?
}

/// A VM folder holding at least one disk image; names in the copy are display-only, never executed.
struct VMDiskCandidate {
    /// The VM folder, or the disk file itself when `isFile` (Podman keeps every machine in one folder).
    let folder: URL
    let disks: [VMDiskFiles.DiskFile]
    let headline: String
    let action: String
    let title: String
    /// Nil when no complete, shell-safe command or known app exists for this disk.
    var button: DiagnosticAction?
    var secondLine: String?
    var isFile = false

    var lastWritten: Date? { disks.compactMap(\.modified).max() }
}
