import Foundation

// MARK: - Marker search

extension ScanPolicy {

    /// Same answer as `markers.contains { (orSuffix && path.hasSuffix($0)) || path.contains($0) }`.
    /// ASCII text without CR/LF has one Character per byte, so a byte search agrees with
    /// the Character-based `contains`; any other path or marker takes the original call.
    /// `wholeComponents` counts a match only where the marker ends in `/` or is followed by `/` or the path's end.
    static func containsAnyMarker(
        _ path: String, _ markers: [String], orSuffix: Bool = false, wholeComponents: Bool = false
    ) -> Bool {
        let asciiResult: Bool?? = path.utf8.withContiguousStorageIfAvailable { pathBytes -> Bool? in
            guard pathBytes.allSatisfy({ $0 < 0x80 }) else { return nil }
            return markers.contains { marker in
                asciiContains(pathBytes, marker, wholeComponents: wholeComponents)
                    ?? fallbackContains(path, marker, orSuffix: orSuffix, wholeComponents: wholeComponents)
            }
        }
        if let asciiResult = asciiResult ?? nil { return asciiResult }
        return markers.contains { fallbackContains(path, $0, orSuffix: orSuffix, wholeComponents: wholeComponents) }
    }

    private static func fallbackContains(_ path: String, _ marker: String, orSuffix: Bool, wholeComponents: Bool) -> Bool {
        if orSuffix && path.hasSuffix(marker) { return true }
        guard wholeComponents, !marker.isEmpty else { return path.contains(marker) }
        if marker.hasSuffix("/") { return path.contains(marker) }
        return path.ranges(of: marker).contains { $0.upperBound == path.endIndex || path[$0.upperBound] == "/" }
    }

    /// nil when the marker is empty, non-ASCII or holds CR/LF (where `\r\n` is one Character).
    private static func asciiContains(
        _ haystack: UnsafeBufferPointer<UInt8>, _ marker: String, wholeComponents: Bool
    ) -> Bool? {
        let result: Bool?? = marker.utf8.withContiguousStorageIfAvailable { needle -> Bool? in
            guard let first = needle.first,
                  needle.allSatisfy({ $0 < 0x80 && $0 != 0x0A && $0 != 0x0D }) else { return nil }
            guard needle.count <= haystack.count else { return false }
            let bounded = wholeComponents && needle.last != slashByte
            for start in 0...(haystack.count - needle.count) where haystack[start] == first {
                guard memcmp(haystack.baseAddress! + start, needle.baseAddress!, needle.count) == 0 else { continue }
                let end = start + needle.count
                if !bounded || end == haystack.count || haystack[end] == slashByte { return true }
            }
            return false
        }
        return result ?? nil
    }

    private static let slashByte = UInt8(ascii: "/")
}
