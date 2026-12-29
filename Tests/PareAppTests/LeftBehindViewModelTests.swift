import PareCore
import XCTest
@testable import PareApp

@MainActor
final class LeftBehindViewModelTests: XCTestCase {

    private func loaded(_ hdiutil: HdiutilStub, openPath: String? = nil) async throws -> LeftBehindViewModel {
        let model = LeftBehindKit.model(hdiutil, openPath: openPath)
        model.reload()
        try await waitUntil { !model.images.isEmpty }
        return model
    }

    private func waitUntil(_ isDone: () -> Bool) async throws {
        for _ in 0..<100 where !isDone() { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(isDone())
    }

    func testNothingShowsWithoutRows() async throws {
        let hdiutil = HdiutilStub(isAttached: false)
        let model = LeftBehindKit.model(hdiutil)

        model.reload()
        try await waitUntil { !hdiutil.commands.isEmpty }
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertTrue(model.isEmpty)
    }

    func testAnEjectedImageKeepsItsRowUntilThePageOpensAgain() async throws {
        let hdiutil = HdiutilStub()
        let model = try await loaded(hdiutil)
        let status = try XCTUnwrap(model.images.first)
        XCTAssertEqual(model.state(of: status), .ready(note: nil))

        model.eject(status)
        XCTAssertEqual(model.state(of: status), .ejecting)
        XCTAssertEqual(model.ejecting, [status.image])
        model.eject(status)
        try await waitUntil { model.ejecting.isEmpty }

        XCTAssertEqual(model.state(of: status), .ejected)
        XCTAssertEqual(model.images, [status])
        XCTAssertEqual(hdiutil.commands.filter { $0 == LeftBehindKit.detach }.count, 1, "The second click did nothing")

        model.reload()
        try await waitUntil { model.images.isEmpty }
    }

    func testAnImageInUseHasNoEject() async throws {
        let hdiutil = HdiutilStub()
        let model = try await loaded(hdiutil, openPath: LeftBehindKit.volume + "/Read Me.pdf")
        let status = try XCTUnwrap(model.images.first)
        XCTAssertEqual(model.state(of: status), .held(reason: "In use by Preview."))

        model.eject(status)

        XCTAssertTrue(model.ejecting.isEmpty)
        XCTAssertFalse(hdiutil.commands.contains(LeftBehindKit.detach))
    }

    func testABusyVolumeSaysSo() async throws {
        let model = try await loaded(HdiutilStub(detachExitCode: 16))
        let status = try XCTUnwrap(model.images.first)

        model.eject(status)
        try await waitUntil { model.ejecting.isEmpty }

        XCTAssertEqual(model.state(of: status), .held(reason: "Still in use."))
    }

    func testNoEjectWhileATaskIsInProgress() async throws {
        let hdiutil = HdiutilStub()
        let model = try await loaded(hdiutil)
        let status = try XCTUnwrap(model.images.first)
        model.busyCheck = { "Uninstalling 2 of 5" }

        model.eject(status)

        XCTAssertEqual(model.state(of: status), .ready(note: "Waiting for “Uninstalling 2 of 5”."))
        XCTAssertFalse(hdiutil.commands.contains(LeftBehindKit.detach))

        model.busyCheck = { nil }
        model.eject(status)
        try await waitUntil { model.ejecting.isEmpty }
        XCTAssertEqual(model.state(of: status), .ejected)
    }

    func testTextsAreShortAndNameTheItem() {
        let image = SnapshotFixtures.idleDiskImage
        XCTAssertEqual(LeftBehindText.reason(for: .unverified), "Pare can't check if it is in use.")
        XCTAssertEqual(LeftBehindText.detail(of: image), "Tidepool-2.4.dmg")
        XCTAssertEqual(
            LeftBehindText.ejectHelp(for: image),
            "Runs: /usr/bin/hdiutil detach /dev/disk4\nThe file Tidepool-2.4.dmg stays."
        )
        XCTAssertEqual(LeftBehindText.announcement(of: .ejected, for: image), "Tidepool Installer: Ejected")
        let writable = SnapshotFixtures.openDiskImages.map(\.image).filter(\.isWritable)
        XCTAssertEqual(writable.map(LeftBehindText.detail(of:)), ["Shared Drafts.dmg · Writable"])
    }
}
