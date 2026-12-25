import XCTest
@testable import PareCore

/// One free-space reader: "available now" never counts purgeable space, and unknown stays unknown.
final class VolumeFreeSpaceTests: XCTestCase {
    private let anywhere = URL(fileURLWithPath: "/")

    func testAvailableNowNeverCountsPurgeableSpace() {
        let cases: [(reading: VolumeFreeSpace?, expected: Int64?)] = [
            (VolumeFreeSpace(importantUsageBytes: 100, availableBytes: 40), 40),
            (VolumeFreeSpace(importantUsageBytes: 100, availableBytes: nil), nil),
            (VolumeFreeSpace(importantUsageBytes: 100, availableBytes: 0), 0),
            (nil, nil),
        ]
        for testCase in cases {
            let provider = FixedVolumeFreeSpace(reading: testCase.reading)
            XCTAssertEqual(provider.bytesAvailableNow(forVolumeContaining: anywhere), testCase.expected, "\(String(describing: testCase.reading))")
        }
    }

    func testAPathThatDoesNotExistIsUnknown() {
        let missing = URL(fileURLWithPath: "/private/tmp/pare-missing-\(UUID().uuidString)")

        XCTAssertNil(SystemVolumeFreeSpace().freeSpace(forVolumeContaining: missing))
        XCTAssertNil(SystemVolumeFreeSpace().bytesAvailableNow(forVolumeContaining: missing))
        XCTAssertNil(SystemVolumeFreeSpace().volumeIdentifier(for: missing))
    }

    func testReadsTheTemporaryFolderVolume() throws {
        let folder = FileManager.default.temporaryDirectory

        XCTAssertGreaterThan(try XCTUnwrap(SystemVolumeFreeSpace().bytesAvailableNow(forVolumeContaining: folder)), 0)
        XCTAssertNotNil(SystemVolumeFreeSpace().freeSpace(forVolumeContaining: folder)?.totalBytes)
    }

    /// Unknown free space must never shorten how long a project has to be idle.
    func testUnknownReadingGivesTheStrictestTier() {
        let unknown: [VolumeFreeSpace?] = [
            nil,
            VolumeFreeSpace(importantUsageBytes: nil, availableBytes: nil, totalBytes: 245_000_000_000),
            VolumeFreeSpace(importantUsageBytes: 1, availableBytes: 1, totalBytes: nil),
        ]
        for reading in unknown {
            XCTAssertEqual(DiskPressure.tier(for: reading), .comfortable, "\(String(describing: reading))")
        }
    }
}
