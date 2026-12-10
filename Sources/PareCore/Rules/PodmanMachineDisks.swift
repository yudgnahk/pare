import Foundation

/// Podman machine homes: `$XDG_DATA_HOME|~/.local/share` and `$XDG_CONFIG_HOME|~/.config`, each `containers/podman/machine`.
enum PodmanMachineRoots {
    static let machineSubpath = "containers/podman/machine"

    static func resolve(environment: [String: String], home: URL) -> (data: [URL], config: [URL]) {
        func roots(_ key: String, default fallback: String) -> [URL] {
            let declared = VMDiskRoots.declaredPath(environment[key], home: home)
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

    /// One candidate per top-level disk file of each provider folder; `cache/` downloads are never listed.
    static func podmanCandidates(dataRoots: [URL], configRoots: [URL]) -> [VMDiskCandidate] {
        dataRoots.flatMap { root in
            podmanProviders.flatMap { provider -> [VMDiskCandidate] in
                let folder = root.appending(path: provider)
                guard VMDiskFiles.isRealFolder(folder) else { return [] }
                let machines = podmanConfigNames(configRoots.map { $0.appending(path: provider) })
                let disks = VMDiskFiles.regularFiles(in: folder) {
                    podmanDiskExtensions.contains(URL(fileURLWithPath: $0).pathExtension.lowercased())
                }
                return disks.map { disk in
                    let name = podmanMachineName(diskFileName: disk.url.lastPathComponent, configNames: machines)
                    return VMDiskCandidate(
                        folder: disk.url, disks: [disk],
                        headline: "Podman machine \"\(name)\" disk",
                        action: "Run `podman machine rm \(name)` if you no longer need it",
                        isFile: true
                    )
                }
            }
        }
    }

    /// The longest configured machine whose name the disk stem equals or starts with (`<name>-<arch>`, 4.x `<name>_<image>`).
    static func podmanMachineName(diskFileName: String, configNames: Set<String>) -> String {
        let stem = URL(fileURLWithPath: diskFileName).deletingPathExtension().lastPathComponent
        let configured = configNames
            .filter { stem == $0 || stem.hasPrefix($0 + "-") || stem.hasPrefix($0 + "_") }
            .max { $0.count < $1.count }
        if let configured { return configured }
        let suffix = podmanArchSuffixes.first { stem.hasSuffix($0) && stem.count > $0.count }
        return suffix.map { String(stem.dropLast($0.count)) } ?? stem
    }

    private static func podmanConfigNames(_ folders: [URL]) -> Set<String> {
        Set(folders.flatMap { folder in
            VMDiskFiles.regularFiles(in: folder) { URL(fileURLWithPath: $0).pathExtension == "json" }
                .map { $0.url.deletingPathExtension().lastPathComponent }
        })
    }
}
