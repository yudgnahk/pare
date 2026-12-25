#if DEBUG
import PareCore

/// Invented disk images and commands for the "Left behind" lists.
extension SnapshotFixtures {
    static let idleDiskImage = OpenDiskImage(
        path: root + "/Downloads/Tidepool-2.4.dmg", device: "/dev/disk4",
        mountPoints: ["/Volumes/Tidepool Installer"], isWritable: false
    )

    static let openDiskImages: [DiskImageStatus] = [
        DiskImageStatus(image: idleDiskImage, hold: nil),
        DiskImageStatus(
            image: OpenDiskImage(
                path: root + "/Desktop/Shared Drafts.dmg", device: "/dev/disk6",
                mountPoints: ["/Volumes/Shared Drafts"], isWritable: true
            ),
            hold: .inUse(by: "Preview")
        ),
    ]

    static let leftoverCommands: [LeftoverCommand] = [
        LeftoverCommand(
            name: "lantern", appName: "Lantern", linkPath: root + "/bin/lantern",
            target: root + "/Applications/Lantern.app/Contents/Resources/bin/lantern"
        ),
        LeftoverCommand(
            name: "lantern-helper", appName: "Lantern", linkPath: root + "/bin/lantern-helper",
            target: root + "/Applications/Lantern.app/Contents/Resources/bin/lantern-helper"
        ),
    ]
}
#endif
