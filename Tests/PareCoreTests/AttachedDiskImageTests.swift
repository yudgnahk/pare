import XCTest
@testable import PareCore

/// Reading `hdiutil info -plist` and telling the user's own images from those of macOS and other tools.
final class AttachedDiskImageTests: XCTestCase {

    private let home = URL(fileURLWithPath: "/Users/sample")

    private func openImage(_ image: [String: Any], visible: Set<String> = [HdiutilFixture.volume]) throws -> OpenDiskImage? {
        let attached = try AttachedDiskImage.parse(HdiutilFixture.list([image]))
        let filter = DiskImageFilter(home: home, userID: 501, visibleVolumes: visible)
        return try filter.openImage(from: XCTUnwrap(attached.first))
    }

    // MARK: - Parsing

    func testReadsEveryPartitionOfOneImage() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
          <key>framework</key><string>710.60.3</string>
          <key>images</key><array><dict>
            <key>image-encrypted</key><false/>
            <key>image-path</key><string>/Users/sample/Downloads/Example.dmg</string>
            <key>image-type</key><string>read/write</string>
            <key>owner-uid</key><integer>501</integer>
            <key>system-entities</key><array>
              <dict><key>content-hint</key><string>GUID_partition_scheme</string><key>dev-entry</key><string>/dev/disk4</string></dict>
              <dict><key>content-hint</key><string>Apple_APFS</string><key>dev-entry</key><string>/dev/disk4s1</string></dict>
              <dict><key>content-hint</key><string>EF57347C-0000-11AA-AA11-00306543ECAC</string><key>dev-entry</key><string>/dev/disk5</string></dict>
              <dict><key>content-hint</key><string>41504653-0000-11AA-AA11-00306543ECAC</string><key>dev-entry</key><string>/dev/disk5s2</string>
                <key>mount-point</key><string>/Volumes/Example Extras</string></dict>
              <dict><key>content-hint</key><string>41504653-0000-11AA-AA11-00306543ECAC</string><key>dev-entry</key><string>/dev/disk5s1</string>
                <key>mount-point</key><string>/Volumes/Example</string></dict>
            </array>
            <key>writeable</key><true/>
          </dict></array>
        </dict></plist>
        """
        let attached = try AttachedDiskImage.parse(Data(xml.utf8))
        let image = try XCTUnwrap(attached.first)

        XCTAssertEqual(attached.count, 1)
        XCTAssertEqual(image.entities.count, 5)
        XCTAssertEqual(image.wholeDisk, "/dev/disk4", "The APFS container is not the image's own disk")
        XCTAssertTrue(image.isWritable)

        let filter = DiskImageFilter(
            home: home, userID: 501, visibleVolumes: ["/Volumes/Example", "/Volumes/Example Extras"]
        )
        let open = try XCTUnwrap(filter.openImage(from: image))
        XCTAssertEqual(open.name, "Example, Example Extras")
        XCTAssertEqual(open.fileName, "Example.dmg")
        XCTAssertTrue(open.isWritable)
        XCTAssertEqual(open.ejectCommand, "/usr/bin/hdiutil detach /dev/disk4")
    }

    func testNoImagesIsAnEmptyList() throws {
        XCTAssertEqual(try AttachedDiskImage.parse(HdiutilFixture.list([])), [])
    }

    func testABrokenAnswerIsAnErrorAndNotNone() throws {
        let noList = try PropertyListSerialization.data(fromPropertyList: ["framework": "710"], format: .xml, options: 0)
        for data in [Data(), Data("hdiutil: info failed".utf8), Data("<plist><dict><key>images</key>".utf8), noList] {
            XCTAssertThrowsError(try AttachedDiskImage.parse(data)) {
                XCTAssertEqual($0 as? DiskImageListError, .unreadable)
            }
        }
    }

    // MARK: - Which images are listed

    func testAnImageTheUserOpenedIsListed() throws {
        XCTAssertEqual(try openImage(HdiutilFixture.image()), OpenDiskImage(
            path: HdiutilFixture.path, device: "/dev/disk4", mountPoints: [HdiutilFixture.volume], isWritable: false
        ))
        for path in ["/Users/sample/Downloads/SETUP.ISO", "/Users/sample/.Trash/Example.dmg", "/Volumes/Stick/Example.dmg"] {
            XCTAssertNotNil(try openImage(HdiutilFixture.image(path: path)), path)
        }
    }

    func testAnImageWithoutAMountPointIsNotListed() throws {
        XCTAssertNil(try openImage(HdiutilFixture.image(volume: nil)))
    }

    func testImagesOfMacOSAndToolsAreNotListed() throws {
        for path in [
            "/System/Library/AssetsV2/Example.dmg",
            "/Library/Developer/CoreSimulator/Images/Example.dmg",
            "/library/Updates/Example.dmg",
            "/Users/sample/Library/Caches/Homebrew/downloads/Example.dmg",
            "/Applications/Example.app/Contents/Resources/Tools.dmg",
            "/private/var/run/com.apple.security.cryptexd/Example.dmg",
            "/var/folders/aa/T/Example.dmg",
            "/private/tmp/Example.dmg",
            "/Users/sample/.tool/Example.dmg",
            "/Users/sample/Backups/Mac.sparsebundle",
            "/Users/sample/Vault.sparseimage",
            "/Users/sample/Disk.img",
            "ram://2048",
            "",
        ] {
            XCTAssertNil(try openImage(HdiutilFixture.image(path: path)), path)
        }
    }

    func testAnUnusualImageIsNotListed() throws {
        let twoDisks = [["dev-entry": "/dev/disk4"], ["dev-entry": "/dev/disk6"], ["mount-point": HdiutilFixture.volume]]
        let noDisk = [["dev-entry": "/dev/disk4s1", "mount-point": HdiutilFixture.volume]]
        let overrides: [(String, [String: Any])] = [
            ("sparse", ["image-type": "sparse disk image"]),
            ("encrypted", ["image-encrypted": true]),
            ("another user", ["owner-uid": 502]),
            ("two disks", ["system-entities": twoDisks]),
            ("no whole disk", ["system-entities": noDisk]),
        ]
        for (name, override) in overrides {
            XCTAssertNil(try openImage(HdiutilFixture.image(overrides: override)), name)
        }
    }

    func testOnlyVolumesFinderShowsAreListed() throws {
        XCTAssertNil(try openImage(HdiutilFixture.image(), visible: []), "Hidden, as an updater mounts its own")
        for volume in ["/Library/Developer/CoreSimulator/Volumes/iOS", "/Volumes/.hidden", "/Volumes/Example/inner", "/Volumes"] {
            XCTAssertNil(try openImage(HdiutilFixture.image(volume: volume), visible: [volume]), volume)
        }
    }

    // MARK: - Command

    func testOnlyAWholeDiskCanBeDetached() {
        XCTAssertEqual(MaintenanceCommand.detach("/dev/disk12")?.arguments, ["detach", "/dev/disk12"])
        for device in ["", "/dev/disk", "/dev/disk4s1", "disk4", "/dev/disk4 -force", "/dev/disk4\n", "/dev/rdisk4", "-force", "/dev/disk٤"] {
            XCTAssertNil(MaintenanceCommand.detach(device), device)
        }
    }
}
