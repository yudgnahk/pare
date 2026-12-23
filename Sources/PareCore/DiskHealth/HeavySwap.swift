import Foundation

/// The one limit above which any screen may call swap heavy, so two screens never disagree.
public enum HeavySwap {
    public static let limitBytes: Int64 = 4 * 1024 * 1024 * 1024

    public static func isReached(_ usedBytes: Int64) -> Bool { usedBytes >= limitBytes }
}
