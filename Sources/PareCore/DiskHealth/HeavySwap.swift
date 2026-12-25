import Foundation

/// The one limit above which any screen may call swap heavy, so two screens never disagree.
public enum HeavySwap {
    public static let limitBytes: Int64 = 4 * 1024 * 1024 * 1024

    public static func isReached(_ usedBytes: Int64) -> Bool { usedBytes >= limitBytes }
}

/// The one limit below which any screen may call the disk low.
public enum LowDisk {
    public static let limitBytes: Int64 = 10_000_000_000

    public static func isReached(freeBytes: Int64) -> Bool { freeBytes < limitBytes }
}
