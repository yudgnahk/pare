import Foundation

/// Reads the disk header breakdown; injectable so the app and tests never depend on the live system.
public protocol DiskHeaderProviding: Sendable {
    func snapshot(volume: URL) async -> DiskHeaderSnapshot
}

/// One kernel swap read and one bounded `tmutil` call, both read-only; each part is nil when its source fails.
public struct SystemDiskHeaderProvider: DiskHeaderProviding {
    public static let commandTimeoutSeconds: TimeInterval = 3

    private let swapUsedBytes: @Sendable () -> Int64?
    private let tmutil: @Sendable (String) async -> String?
    private let freeSpace: any VolumeFreeSpaceProviding

    public init() {
        let runner = ToolCommandRunner(timeoutSeconds: Self.commandTimeoutSeconds)
        self.init(
            swapUsedBytes: { SwapUsage.currentUsedBytes() },
            tmutil: { volume in
                await runner.capture(executable: URL(fileURLWithPath: "/usr/bin/tmutil"), arguments: ["listlocalsnapshots", volume])
            },
            freeSpace: SystemVolumeFreeSpace()
        )
    }

    init(
        swapUsedBytes: @escaping @Sendable () -> Int64?,
        tmutil: @escaping @Sendable (String) async -> String?,
        freeSpace: any VolumeFreeSpaceProviding
    ) {
        self.swapUsedBytes = swapUsedBytes
        self.tmutil = tmutil
        self.freeSpace = freeSpace
    }

    public func snapshot(volume: URL) async -> DiskHeaderSnapshot {
        let reading = freeSpace.freeSpace(forVolumeContaining: volume)
        let snapshotOutput = await tmutil(volume.path)
        return DiskHeaderSnapshot(
            purgeableBytes: DiskHeaderSnapshot.purgeableBytes(
                importantUsage: reading?.importantUsageBytes, available: reading?.availableBytes
            ),
            swapUsedBytes: swapUsedBytes(),
            localSnapshotCount: snapshotOutput.flatMap(LocalSnapshotParser.count(fromTmutilOutput:))
        )
    }
}
