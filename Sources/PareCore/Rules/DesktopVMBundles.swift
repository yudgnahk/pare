import Foundation

/// A desktop hypervisor's default VM library: one `.<bundleExtension>` package per VM, directly inside `relativePath`.
struct DesktopVMLibrary {
    let relativePath: String
    let bundleExtension: String
    let product: String
    let action: String
    let bundleID: String
    /// The app's name on its button.
    let appName: String

    static let defaults: [DesktopVMLibrary] = [
        DesktopVMLibrary(
            relativePath: "Parallels", bundleExtension: "pvm", product: "Parallels",
            action: "Delete it from Parallels Desktop if you no longer need it",
            bundleID: "com.parallels.desktop.console", appName: "Parallels"
        ),
        DesktopVMLibrary(
            relativePath: "Library/Containers/com.utmapp.UTM/Data/Documents", bundleExtension: "utm", product: "UTM",
            action: "Delete it in UTM if you no longer need it",
            bundleID: "com.utmapp.UTM", appName: "UTM"
        ),
        // Fusion shows the folder as "Virtual Machines"; whether it carries `.localized` depends on the release.
        DesktopVMLibrary(
            relativePath: "Documents/Virtual Machines.localized", bundleExtension: "vmwarevm", product: "VMware Fusion",
            action: "Delete it in VMware Fusion if you no longer need it",
            bundleID: "com.vmware.fusion", appName: "VMware Fusion"
        ),
        DesktopVMLibrary(
            relativePath: "Documents/Virtual Machines", bundleExtension: "vmwarevm", product: "VMware Fusion",
            action: "Delete it in VMware Fusion if you no longer need it",
            bundleID: "com.vmware.fusion", appName: "VMware Fusion"
        ),
    ]
}

extension VMDiskImagesRule {
    /// One candidate per real (non-symlink) VM bundle directly in each default library; custom locations are not searched.
    static func desktopBundleCandidates(home: URL, libraries: [DesktopVMLibrary] = DesktopVMLibrary.defaults) -> [VMDiskCandidate] {
        // Deduped by physical folder, so a `Virtual Machines` symlink to the `.localized` library is read once.
        VMDiskRoots.unique(libraries, by: { home.appending(path: $0.relativePath) }).flatMap { library -> [VMDiskCandidate] in
            VMDiskFiles.childFolders(of: home.appending(path: library.relativePath)).compactMap { bundle in
                guard bundle.pathExtension.lowercased() == library.bundleExtension else { return nil }
                let name = bundle.deletingPathExtension().lastPathComponent
                let modified = try? bundle.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                return VMDiskCandidate(
                    folder: bundle,
                    // The bundle stands in for its disks, whose layout differs per vendor.
                    disks: [VMDiskFiles.DiskFile(url: bundle, modified: modified)],
                    headline: "\(library.product) VM \"\(name)\"",
                    action: library.action,
                    title: "\(library.product) VM \"\(name)\"",
                    button: .openApp(bundleID: library.bundleID, name: library.appName)
                )
            }
        }
    }
}
