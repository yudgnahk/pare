import XCTest
import PareCore
@testable import PareApp

/// Free space macOS does not report is shown as unknown, never as a full disk.
final class VolumeUsageTests: XCTestCase {
    private let unknown = VolumeUsage(name: "HD", totalBytes: 1_000, availableBytes: nil)

    func testUnknownFreeSpaceIsNotAFullDisk() {
        XCTAssertEqual(unknown.availableText, "—")
        XCTAssertEqual(unknown.usedText, "—")
        XCTAssertNil(unknown.usedFraction)
        XCTAssertNil(unknown.availableFraction)
        XCTAssertEqual(unknown.fraction(of: 500), 0)
        XCTAssertEqual(SystemStatusLine.make(nil, volume: unknown).text, "All normal.")
    }

    func testKnownFreeSpace() {
        let usage = VolumeUsage(name: "HD", totalBytes: 1_000, availableBytes: 250)

        XCTAssertEqual(usage.usedBytes, 750)
        XCTAssertEqual(usage.usedFraction, 0.75)
        XCTAssertEqual(usage.availableFraction, 0.25)
        XCTAssertEqual(usage.fraction(of: 500), 0.5)
        XCTAssertEqual(usage.fraction(of: 900), 0.75, "never more than what is used")
        XCTAssertEqual(usage.availableText, ScanReportPresenter.formatBytes(250))
    }

    func testAFullDiskIsStillZero() {
        let full = VolumeUsage(name: "HD", totalBytes: 1_000, availableBytes: 0)

        XCTAssertEqual(full.availableText, ScanReportPresenter.formatBytes(0))
        XCTAssertEqual(SystemStatusLine.make(nil, volume: full).text, "Disk space is low.")
    }

    @MainActor
    func testModelKeepsAMissingValueUnknown() {
        let cases: [(reading: VolumeFreeSpace?, usageKnown: Bool, available: Int64?)] = [
            (VolumeFreeSpace(importantUsageBytes: 300, availableBytes: 200, totalBytes: 1_000), true, 300),
            (VolumeFreeSpace(importantUsageBytes: nil, availableBytes: 200, totalBytes: 1_000), true, nil),
            (VolumeFreeSpace(importantUsageBytes: 300, availableBytes: 200, totalBytes: nil), false, nil),
            (nil, false, nil),
        ]
        for testCase in cases {
            let model = VolumeUsageModel(headerProvider: EmptyHeader(), freeSpace: CannedFreeSpace(reading: testCase.reading))
            model.refresh()
            XCTAssertEqual(model.usage != nil, testCase.usageKnown, "\(String(describing: testCase.reading))")
            XCTAssertEqual(model.usage?.availableBytes, testCase.available, "\(String(describing: testCase.reading))")
        }
    }
}

private struct CannedFreeSpace: VolumeFreeSpaceProviding {
    let reading: VolumeFreeSpace?

    func freeSpace(forVolumeContaining url: URL) -> VolumeFreeSpace? { reading }
}

private struct EmptyHeader: DiskHeaderProviding {
    func snapshot(volume: URL) async -> DiskHeaderSnapshot {
        DiskHeaderSnapshot(purgeableBytes: nil, swapUsedBytes: nil, localSnapshotCount: nil)
    }
}
