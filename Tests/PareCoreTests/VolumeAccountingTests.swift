import XCTest
@testable import PareCore

/// Other APFS volumes and unaccounted space make a walk's total reach the container's used space.
final class VolumeAccountingTests: XCTestCase {

    private func plist(_ containers: [[String: Any]]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: ["Containers": containers], format: .xml, options: 0)
    }

    private func volume(_ device: String, _ name: String, _ role: String, _ bytes: Int64) -> [String: Any] {
        ["DeviceIdentifier": device, "Name": name, "Roles": [role], "CapacityInUse": bytes]
    }

    private var startup: [String: Any] {
        [
            "ContainerReference": "disk3",
            "CapacityCeiling": Int64(245_000_000_000),
            "CapacityFree": Int64(29_000_000_000),
            "Volumes": [
                volume("disk3s1", "Macintosh HD", "System", 13_800_000_000),
                volume("disk3s2", "Preboot", "Preboot", 9_600_000_000),
                volume("disk3s3", "Recovery", "Recovery", 1_500_000_000),
                volume("disk3s5", "Data", "Data", 190_000_000_000),
                volume("disk3s6", "VM", "VM", 24_576),
            ],
        ]
    }

    func testParsePicksTheContainerHoldingTheDataVolume() throws {
        let other: [String: Any] = [
            "CapacityCeiling": Int64(5_000_000_000), "CapacityFree": Int64(2_000_000_000),
            "Volumes": [volume("disk2s1", "Recovery", "Recovery", 2_500_000_000)],
        ]
        let container = try XCTUnwrap(APFSContainerUsage.parse(plist: try plist([other, startup]), dataDevice: "disk3s5"))

        XCTAssertEqual(container.usedBytes, 216_000_000_000)
        XCTAssertEqual(container.volumes.map(\.deviceIdentifier), ["disk3s1", "disk3s2", "disk3s3", "disk3s5", "disk3s6"])
    }

    func testOddOutputParsesToNil() throws {
        XCTAssertNil(APFSContainerUsage.parse(plist: Data("not a plist".utf8), dataDevice: "disk3s5"))
        XCTAssertNil(APFSContainerUsage.parse(plist: try plist([startup]), dataDevice: "disk9s9"))
        var broken = startup
        broken["CapacityFree"] = Int64(300_000_000_000)
        XCTAssertNil(APFSContainerUsage.parse(plist: try plist([broken]), dataDevice: "disk3s5"))
    }

    func testSystemRootSkipsSystemAndDataAndAddsUpToUsed() throws {
        let container = try XCTUnwrap(APFSContainerUsage.parse(plist: try plist([startup]), dataDevice: "disk3s5"))

        let result = VolumeAccounting.reconcile(container: container, measuredBytes: 180_000_000_000, root: .systemRoot)

        XCTAssertEqual(result.systemRows.map(\.name), ["Boot files", "Recovery"], "the tiny VM volume is left out")
        XCTAssertEqual(result.unaccountedBytes, 216_000_000_000 - 180_000_000_000 - 9_600_000_000 - 1_500_000_000)
        XCTAssertEqual(result.measuredBytes + result.systemRows.reduce(0) { $0 + $1.bytes } + result.unaccountedBytes, result.usedBytes)
    }

    func testDataVolumeRootListsTheSystemVolume() throws {
        let container = try XCTUnwrap(APFSContainerUsage.parse(plist: try plist([startup]), dataDevice: "disk3s5"))

        let result = VolumeAccounting.reconcile(container: container, measuredBytes: 170_000_000_000, root: .dataVolume)

        XCTAssertEqual(result.systemRows.map(\.name), ["macOS", "Boot files", "Recovery"])
    }

    func testOvermeasuredWalkNeverGoesNegative() throws {
        let container = try XCTUnwrap(APFSContainerUsage.parse(plist: try plist([startup]), dataDevice: "disk3s5"))

        let result = VolumeAccounting.reconcile(container: container, measuredBytes: 300_000_000_000, root: .dataVolume)

        XCTAssertEqual(result.unaccountedBytes, 0)
    }

    func testMeasuredRootOnlyForTheVolumeRoots() {
        XCTAssertEqual(VolumeAccounting.MeasuredRoot(path: "/"), .systemRoot)
        XCTAssertEqual(VolumeAccounting.MeasuredRoot(path: "/System/Volumes/Data/"), .dataVolume)
        XCTAssertNil(VolumeAccounting.MeasuredRoot(path: "/Users"))
    }

    func testStartupDataDeviceIsReadable() {
        XCTAssertNotNil(APFSContainerReader.deviceIdentifier(mountedAt: "/"))
    }
}
