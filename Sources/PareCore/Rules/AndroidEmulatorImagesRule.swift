import Foundation

/// Android emulator devices (`*.avd` folders), one finding each. Explain-only: Device Manager
/// or `avdmanager` also drops the registering `<name>.ini`, which a Finder delete would leave dangling.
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

    static let deleteCommand = "avdmanager delete avd -n"
    static let unregisteredTag = "Not registered"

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
        let action = candidate.isRegistered
            ? "Delete it in Android Studio's Device Manager, or run `avdmanager delete avd -n \(candidate.name)`"
            : "Not registered with Android Studio; quit the emulator, then delete the folder in Finder if you no longer need it"
        let button: DiagnosticAction? = candidate.isRegistered
            ? DiagnosticCommand.make(Self.deleteCommand, name: candidate.name).map(DiagnosticAction.copyCommand)
            : .revealInFinder(path: candidate.folder.path)
        let brief = DiagnosticBrief(
            kind: .androidEmulatorImages, title: headline,
            fact: DiagnosticBrief.sizeFact(bytes: size.bytes, isComplete: size.isComplete),
            tag: candidate.isRegistered ? nil : Self.unregisteredTag
        )
        return ScanFinding(
            category: category,
            riskLevel: riskLevel,
            reason: "\(headline) — \(action)",
            path: candidate.folder.path,
            sizeBytes: size.bytes,
            lastUsed: candidate.lastWritten,
            confidence: confidence,
            annotations: [.explainOnly(action: action)] + (button.map { [.noteAction($0)] } ?? []) + [.brief(brief)],
            isSizeComplete: size.isComplete
        )
    }

    // MARK: - Detection

    static func candidates(in root: URL) -> [AndroidAVDCandidate] {
        let registered = registrations(in: root)
        return VMDiskFiles.childFolders(of: root).compactMap { folder in
            guard let folderName = avdName(folder.lastPathComponent) else { return nil }
            let registeredName = registered[ScanPolicy.canonicalPathKey(folder.path)]
            let configs = VMDiskFiles.regularFiles(in: folder, named: [configFileName])
            guard let config = configs.first else { return nil }
            let disks = VMDiskFiles.regularFiles(in: folder) { file in
                let lower = file.lowercased()
                return diskExtensions.contains { lower.hasSuffix($0) }
            }
            let newestDisk = disks.compactMap(\.modified).max()
            return AndroidAVDCandidate(
                folder: folder, name: registeredName ?? folderName,
                lastWritten: newestDisk ?? config.modified, isRegistered: registeredName != nil
            )
        }
    }

    /// Larger `.ini` files are not AVD registrations and are not read.
    static let registrationMaxBytes = 64 * 1024

    /// Canonical AVD folder key → device name, from each `<name>.ini` in `root` whose `path=` or `path.rel=`
    /// (relative to the root's parent, e.g. `avd/bar.avd`) names that folder; the folder name may differ from `<name>`.
    static func registrations(in root: URL) -> [String: String] {
        let inis = VMDiskFiles.regularFiles(in: root) { $0.lowercased().hasSuffix(".ini") }
            .sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
        var result: [String: String] = [:]
        for ini in inis {
            let name = ini.url.deletingPathExtension().lastPathComponent
            for target in registeredFolders(ini: ini.url, root: root) where result[target] == nil {
                result[target] = name
            }
        }
        return result
    }

    private static func registeredFolders(ini: URL, root: URL) -> [String] {
        guard let size = try? ini.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= registrationMaxBytes,
              let data = try? Data(contentsOf: ini) else { return [] }
        let values = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).reduce(into: [String: String]()) {
            let parts = $1.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, !parts[1].isEmpty { $0[parts[0]] = parts[1] }
        }
        let absolute = values["path"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
        let relative = values["path.rel"].flatMap { rel -> URL? in
            rel.hasPrefix("/") ? nil : root.deletingLastPathComponent().appending(path: rel)
        }
        return [absolute, relative].compactMap { $0.map { ScanPolicy.canonicalPathKey($0.standardizedFileURL.path) } }
    }

    /// The device name from a `<name>.avd` folder name; nil for anything else.
    static func avdName(_ folderName: String) -> String? {
        guard folderName.lowercased().hasSuffix(avdFolderExtension) else { return nil }
        let stem = String(folderName.dropLast(avdFolderExtension.count))
        return stem.isEmpty ? nil : stem
    }
}

/// An AVD folder holding `config.ini`; the name (registered, else the folder stem) is display-only, never executed.
struct AndroidAVDCandidate {
    let folder: URL
    let name: String
    let lastWritten: Date?
    /// A `.ini` in the AVD home points at the folder; without one Device Manager and `avdmanager` cannot see the device.
    let isRegistered: Bool
}
