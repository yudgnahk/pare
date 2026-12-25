import AppKit
import Combine
import Foundation
import PareCore

/// Startup-volume capacity snapshot for the disk rings (read-only).
struct VolumeUsage: Equatable, Sendable {
    let name: String
    let totalBytes: Int64
    /// Nil when macOS does not say; never shown as 0, which reads as a full disk.
    let availableBytes: Int64?

    static let fallbackName = "Macintosh HD"

    static func name(of volume: URL) -> String {
        (try? volume.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName ?? fallbackName
    }

    var usedBytes: Int64? { availableBytes.map { max(totalBytes - $0, 0) } }

    var usedFraction: Double? { share(usedBytes) }
    var availableFraction: Double? { share(availableBytes) }

    var usedText: String { Self.text(usedBytes) }
    var availableText: String { Self.text(availableBytes) }

    /// Share of the whole disk that `bytes` represents, clamped to what is actually used; 0 when unknown.
    func fraction(of bytes: Int64) -> Double {
        share(usedBytes.map { min(bytes, $0) }) ?? 0
    }

    private func share(_ bytes: Int64?) -> Double? {
        guard let bytes, totalBytes > 0 else { return nil }
        return Double(bytes) / Double(totalBytes)
    }

    private static func text(_ bytes: Int64?) -> String {
        bytes.map { ScanReportPresenter.formatBytes($0) } ?? "—"
    }
}

@MainActor
final class VolumeUsageModel: ObservableObject {
    @Published private(set) var usage: VolumeUsage?
    /// Purgeable space, swap and local snapshots; refreshed off the main actor and less often than `usage`.
    @Published private(set) var header: DiskHeaderSnapshot?

    /// Free space also changes outside Pare (emptying the Trash, purgeable space), so poll cheaply.
    static let pollInterval: TimeInterval = 30
    /// The header runs `sysctl` and `tmutil`; sidebar selection changes must not spawn them each time.
    static let headerMinimumInterval: TimeInterval = 25

    private let volumeURL: URL
    private let headerProvider: any DiskHeaderProviding
    private let freeSpace: any VolumeFreeSpaceProviding
    private var headerTask: Task<Void, Never>?
    private var headerRefreshedAt: Date?
    private var observers: Set<AnyCancellable> = []

    init(
        volumeURL: URL = URL(fileURLWithPath: "/"),
        headerProvider: any DiskHeaderProviding = SystemDiskHeaderProvider(),
        freeSpace: any VolumeFreeSpaceProviding = SystemVolumeFreeSpace()
    ) {
        self.volumeURL = volumeURL
        self.headerProvider = headerProvider
        self.freeSpace = freeSpace
        Timer.publish(every: Self.pollInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &observers)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &observers)
    }

    /// Cheap metadata read; safe to call on appear and after scans/cleanups.
    func refresh() {
        guard let reading = freeSpace.freeSpace(forVolumeContaining: volumeURL), let total = reading.totalBytes else {
            usage = nil
            return
        }
        usage = VolumeUsage(
            name: VolumeUsage.name(of: volumeURL), totalBytes: total, availableBytes: reading.importantUsageBytes
        )
        refreshHeader()
    }

    private func refreshHeader() {
        guard headerTask == nil else { return }
        if let headerRefreshedAt, Date().timeIntervalSince(headerRefreshedAt) < Self.headerMinimumInterval { return }
        let provider = headerProvider
        let volume = volumeURL
        headerTask = Task { [weak self] in
            let snapshot = await Task.detached(priority: .utility) { await provider.snapshot(volume: volume) }.value
            self?.header = snapshot
            self?.headerRefreshedAt = Date()
            self?.headerTask = nil
        }
    }
}
