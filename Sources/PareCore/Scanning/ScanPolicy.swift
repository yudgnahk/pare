import Foundation

/// The only home of path safety logic, shared by scanning and cleanup and split over the `ScanPolicy+*` files.
/// `ScanPolicySnapshotTests` pins the contents of every marker list.
public enum ScanPolicy {
    public static let largeFileThresholdBytes: Int64 = 50 * 1024 * 1024

    public static func isLargeFile(_ bytes: Int64) -> Bool {
        bytes > largeFileThresholdBytes
    }
}
