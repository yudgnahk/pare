import Foundation

/// Picks a name people can read; some apps declare one made only of blank characters.
enum AppDisplayName {
    private static let brailleBlank: UInt32 = 0x2800

    static func pick(_ declared: [String?], fileName: String, bundleID: String?) -> String {
        (declared + [fileName, bundleID]).compactMap { $0 }.first(where: isVisible) ?? fileName
    }

    static func isVisible(_ name: String) -> Bool {
        name.unicodeScalars.contains { scalar in
            guard scalar.value != brailleBlank, !scalar.properties.isWhitespace,
                  !scalar.properties.isDefaultIgnorableCodePoint else { return false }
            switch scalar.properties.generalCategory {
            case .control, .format, .unassigned, .surrogate: return false
            default: return true
            }
        }
    }
}
