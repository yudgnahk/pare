import Foundation

/// Podman machine homes: `$XDG_DATA_HOME|~/.local/share` and `$XDG_CONFIG_HOME|~/.config`, each `containers/podman/machine`.
enum PodmanMachineRoots {
    static let machineSubpath = "containers/podman/machine"

    static func resolve(environment: [String: String], home: URL) -> (data: [URL], config: [URL]) {
        func roots(_ key: String, default fallback: String) -> [URL] {
            let declared = ScanPolicy.declaredPath(environment[key], home: home)
            let candidates = [declared, home.appending(path: fallback)].compactMap { $0 }
            return VMDiskRoots.unique(candidates.map { $0.appending(path: machineSubpath) }, by: { $0 })
        }
        return (roots("XDG_DATA_HOME", default: ".local/share"), roots("XDG_CONFIG_HOME", default: ".config"))
    }
}

extension VMDiskImagesRule {
    static let podmanProviders = ["applehv", "libkrun", "qemu"]
    static let podmanDiskExtensions: Set<String> = ["raw", "qcow2"]
    static let podmanArchSuffixes = ["-arm64", "-amd64", "-aarch64", "-x86_64"]

    /// Config JSON larger than this is not a Podman machine config and is not read.
    static let podmanConfigMaxBytes = 1024 * 1024

    /// A machine config: its name (the JSON file stem) and the disk path it records, when it records one.
    struct PodmanMachineConfig: Equatable {
        let name: String
        let imagePath: String?
    }

    /// One candidate per top-level disk file of each provider folder; `cache/` downloads are never listed.
    static func podmanCandidates(dataRoots: [URL], configRoots: [URL]) -> [VMDiskCandidate] {
        dataRoots.flatMap { root in
            podmanProviders.flatMap { provider -> [VMDiskCandidate] in
                let folder = root.appending(path: provider)
                guard VMDiskFiles.isRealFolder(folder) else { return [] }
                let configs = podmanConfigs(configRoots.map { $0.appending(path: provider) })
                let disks = VMDiskFiles.regularFiles(in: folder) {
                    podmanDiskExtensions.contains(URL(fileURLWithPath: $0).pathExtension.lowercased())
                }
                return disks.map { podmanCandidate(disk: $0, configs: configs) }
            }
        }
    }

    private static func podmanCandidate(disk: VMDiskFiles.DiskFile, configs: [PodmanMachineConfig]) -> VMDiskCandidate {
        let fileName = disk.url.lastPathComponent
        guard let name = podmanMachineName(disk: disk.url, configs: configs) else {
            return VMDiskCandidate(
                folder: disk.url, disks: [disk],
                headline: "Podman machine disk \"\(fileName)\"",
                action: "No Podman machine config found for this disk; check `podman machine ls`",
                title: "Podman disk \"\(fileName)\"", button: .copyCommand("podman machine ls"),
                isFile: true
            )
        }
        return VMDiskCandidate(
            folder: disk.url, disks: [disk],
            headline: "Podman machine \"\(name)\" disk",
            action: "Run `podman machine rm \(name)` if you no longer need it",
            title: "Podman VM \"\(name)\"",
            button: DiagnosticCommand.make("podman machine rm", name: name).map(DiagnosticAction.copyCommand),
            isFile: true
        )
    }

    /// The machine owning a disk: the config recording its path, else `<name>-<arch>`, `<name>`, then 4.x `<name>_<image>`.
    /// Name fallbacks consider only configs that record no path; any other `<name>-…` stem never matches.
    static func podmanMachineName(disk: URL, configs: [PodmanMachineConfig]) -> String? {
        let diskKey = ScanPolicy.canonicalPathKey(disk.path)
        if let recorded = configs.first(where: { $0.imagePath.map(ScanPolicy.canonicalPathKey) == diskKey }) {
            return recorded.name
        }
        let stem = disk.deletingPathExtension().lastPathComponent
        let names = configs.filter { $0.imagePath == nil }.map(\.name)
        if let archMatch = names.first(where: { name in podmanArchSuffixes.contains { stem == name + $0 } }) {
            return archMatch
        }
        if names.contains(stem) { return stem }
        return names.filter { stem.hasPrefix($0 + "_") }.max { $0.count < $1.count }
    }

    private static func podmanConfigs(_ folders: [URL]) -> [PodmanMachineConfig] {
        folders.flatMap { folder in
            VMDiskFiles.regularFiles(in: folder) { URL(fileURLWithPath: $0).pathExtension == "json" }
                .map { PodmanMachineConfig(name: $0.url.deletingPathExtension().lastPathComponent, imagePath: imagePath(in: $0.url)) }
        }
    }

    private struct ConfigJSON: Decodable {
        struct VMFile: Decodable { let Path: String? }
        let ImagePath: VMFile?
    }

    /// `ImagePath.Path` from a machine config; nil when the file is oversized, unreadable or records no path.
    private static func imagePath(in config: URL) -> String? {
        guard let size = try? config.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= podmanConfigMaxBytes,
              let data = try? Data(contentsOf: config),
              let path = (try? JSONDecoder().decode(ConfigJSON.self, from: data))?.ImagePath?.Path,
              path.hasPrefix("/") else { return nil }
        return path
    }
}
