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

    /// Two Pare may take, two in a folder of the administrator, one of them with a quote to escape.
    static let leftoverCommands: [LeftoverCommandStatus] = [
        leftover("lantern", of: "Lantern", in: root + "/bin", hold: nil),
        leftover("lantern-helper", of: "Lantern", in: root + "/bin", hold: nil),
        leftover("tide", of: "Tidepool", in: "/usr/local/bin", hold: .notYours),
        leftover("tide's-log", of: "Tidepool", in: "/usr/local/bin", hold: .notYours),
        leftover("wren", of: "Wren", in: root + "/bin", hold: .excluded),
    ]

    static let leftoverOutcomes: [LeftoverCommand.ID: LeftoverCommandOutcome] = [
        leftoverCommands[0].id: .trashed, leftoverCommands[1].id: .changed,
    ]

    private static func leftover(
        _ name: String, of app: String, in folder: String, hold: LeftoverCommandHold?
    ) -> LeftoverCommandStatus {
        LeftoverCommandStatus(
            command: LeftoverCommand(
                name: name, appName: app, linkPath: folder + "/" + name,
                target: root + "/Applications/\(app).app/Contents/Resources/bin/" + name
            ),
            hold: hold
        )
    }

    /// What History keeps after the two links above were moved.
    static let leftoverTransaction = CleanupTransaction(
        profileName: LeftoverCommandRemover.recordName, isDryRun: false,
        items: leftoverCommands.prefix(2).map {
            CleanupItem(
                originalPath: $0.command.linkPath, trashedPath: root + "/.Trash/" + $0.command.name, sizeBytes: 0,
                reason: "Command left by \($0.command.appName)", riskLevel: .review
            )
        }
    )
}
#endif
