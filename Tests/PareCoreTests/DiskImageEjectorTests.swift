import XCTest
@testable import PareCore

/// Listing and ejecting against scripted answers: no real `hdiutil`, `lsof` or volume.
final class DiskImageEjectorTests: XCTestCase {

    private static let list = "/usr/bin/hdiutil info -plist"
    private static let detach = "/usr/bin/hdiutil detach /dev/disk4"

    private let image = OpenDiskImage(
        path: HdiutilFixture.path, device: "/dev/disk4", mountPoints: [HdiutilFixture.volume], isWritable: false
    )

    private func ejector(
        _ hdiutil: ScriptedHdiutil, openFiles: OpenFileSnapshot? = .nothingOpen, programs: [String]? = ["/sbin/launchd"]
    ) -> DiskImageEjector {
        DiskImageEjector(
            reader: hdiutil, detacher: hdiutil, openFiles: CountingSnapshotProvider(snapshot: openFiles),
            runningExecutables: FixedRunningExecutables(paths: programs),
            visibleVolumes: { [HdiutilFixture.volume, "/Volumes/Other"] },
            home: URL(fileURLWithPath: "/Users/sample"), userID: 501, baseEnvironment: [:]
        )
    }

    private func attached() throws -> Data { try HdiutilFixture.list([HdiutilFixture.image()]) }
    private func none() throws -> Data { try HdiutilFixture.list([]) }

    private func holding(_ path: String, command: String = "Preview") -> OpenFileSnapshot {
        OpenFileSnapshot(lsofFieldOutput: "p12\nc\(command)\nn\(path)\n")
    }

    // MARK: - List

    func testAnIdleImageHasNoHold() async throws {
        let hdiutil = ScriptedHdiutil([try attached()])

        let found = try await ejector(hdiutil).openImages()

        XCTAssertEqual(found, [DiskImageStatus(image: image, hold: nil)])
        XCTAssertEqual(hdiutil.commands, [Self.list])
    }

    func testWhatKeepsAnImage() async throws {
        let file = HdiutilFixture.volume + "/Read Me.pdf"
        let app = HdiutilFixture.volume + "/Example.app/Contents/MacOS/example-bin"
        let cases: [(name: String, files: OpenFileSnapshot?, programs: [String]?, hold: DiskImageHold?)] = [
            ("open file", holding(file), [], .inUse(by: "Preview")),
            ("escaped name", holding(file, command: "Text\\x20Edit"), [], .inUse(by: "Text Edit")),
            ("unnamed process", OpenFileSnapshot(lsofFieldOutput: "p12\nn\(file)\n"), [], .inUse(by: nil)),
            ("app runs from it", .nothingOpen, [app], .inUse(by: "Example")),
            ("tool runs from it", .nothingOpen, [HdiutilFixture.volume + "/setup"], .inUse(by: "setup")),
            ("no open files", nil, [], .unverified),
            ("no process list", .nothingOpen, nil, .unverified),
            ("no open files, app known", nil, [app], .inUse(by: "Example")),
            ("another volume", holding("/Volumes/Example Installer 2/a"), ["/Volumes/Example Installer 2/b"], nil),
        ]
        for testCase in cases {
            let model = ejector(ScriptedHdiutil([try attached()]), openFiles: testCase.files, programs: testCase.programs)
            let found = try await model.openImages()
            XCTAssertEqual(found.map(\.hold), [testCase.hold], testCase.name)
        }
    }

    func testAnUnreadableListIsAnError() async throws {
        for answer in [nil, Data("broken".utf8)] {
            do {
                _ = try await ejector(ScriptedHdiutil([answer])).openImages()
                XCTFail("Expected DiskImageListError.unreadable")
            } catch {
                XCTAssertEqual(error as? DiskImageListError, .unreadable)
            }
        }
    }

    // MARK: - Eject

    func testEjectRunsExactlyOneDetachAndReadsAgain() async throws {
        let hdiutil = ScriptedHdiutil([try attached(), try none()])

        let outcome = await ejector(hdiutil).eject(image)

        XCTAssertEqual(outcome, .ejected)
        XCTAssertEqual(hdiutil.commands, [Self.list, Self.detach, Self.list])
        XCTAssertFalse(hdiutil.commands.contains { $0.contains("-force") })
    }

    func testAnImageInUseIsNotDetached() async throws {
        let cases: [(files: OpenFileSnapshot?, hold: DiskImageHold)] = [
            (holding(HdiutilFixture.volume + "/a"), .inUse(by: "Preview")), (nil, .unverified),
        ]
        for testCase in cases {
            let hdiutil = ScriptedHdiutil([try attached()])
            let outcome = await ejector(hdiutil, openFiles: testCase.files).eject(image)
            XCTAssertEqual(outcome, .held(testCase.hold))
            XCTAssertFalse(hdiutil.commands.contains(Self.detach))
        }
    }

    func testAChangedListStopsTheEject() async throws {
        let changed: [(String, [String: Any])] = [
            ("another image on the device", HdiutilFixture.image(path: "/Users/sample/Downloads/Other.dmg")),
            ("another device", HdiutilFixture.image(disk: "/dev/disk7")),
            ("another volume", HdiutilFixture.image(volume: "/Volumes/Other")),
            ("no volume", HdiutilFixture.image(volume: nil)),
        ]
        for (name, now) in changed {
            let hdiutil = ScriptedHdiutil([try HdiutilFixture.list([now])])
            let outcome = await ejector(hdiutil).eject(image)
            XCTAssertEqual(outcome, .changed, name)
            XCTAssertEqual(hdiutil.commands, [Self.list], name)
        }
    }

    func testAnImageThatIsAlreadyGoneNeedsNoCommand() async throws {
        let hdiutil = ScriptedHdiutil([try none()])

        let outcome = await ejector(hdiutil).eject(image)

        XCTAssertEqual(outcome, .ejected)
        XCTAssertEqual(hdiutil.commands, [Self.list])
    }

    func testAFailedDetachIsNeverEjected() async throws {
        let cases: [(exitCode: Int32?, outcome: DiskImageEjectOutcome)] = [
            (16, .held(.inUse(by: nil))), (1, .failed), (nil, .failed), (0, .failed),
        ]
        for testCase in cases {
            let hdiutil = ScriptedHdiutil([try attached()], detachExitCode: testCase.exitCode)
            let outcome = await ejector(hdiutil).eject(image)
            XCTAssertEqual(outcome, testCase.outcome, "\(String(describing: testCase.exitCode))")
            XCTAssertEqual(hdiutil.commands, [Self.list, Self.detach, Self.list], "Tried once")
        }
    }

    func testAnImageThatOnlyLostItsVolumeIsNotEjected() async throws {
        let unmounted = try HdiutilFixture.list([HdiutilFixture.image(volume: nil)])

        let outcome = await ejector(ScriptedHdiutil([try attached(), unmounted])).eject(image)

        XCTAssertEqual(outcome, .failed)
    }

    func testAnUnreadableListBeforeOrAfterIsUnknown() async throws {
        let before = ScriptedHdiutil([nil])
        let first = await ejector(before).eject(image)
        XCTAssertEqual(first, .unknown)
        XCTAssertEqual(before.commands, [Self.list])

        let second = await ejector(ScriptedHdiutil([try attached(), nil])).eject(image)
        XCTAssertEqual(second, .unknown)
    }
}
