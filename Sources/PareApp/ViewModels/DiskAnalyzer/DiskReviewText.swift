import Foundation
import PareCore

/// Why the selected Disk Analyzer item can't be added to Review.
enum DiskReviewText {
    static let notChecked = "Pare only cleans what Smart Scan checked."
    static let removeYourself = "Show in Finder to remove it yourself."

    static func notChecked(path: String) -> String {
        notChecked(path: path, isDeletable: FileManager.default.isDeletableFile(atPath: path))
    }

    /// Never points at Finder for macOS files, or for data Pare protects, such as a VM disk.
    static func notChecked(path: String, isDeletable: Bool) -> String {
        let url = URL(fileURLWithPath: path)
        guard isDeletable, !ScanPolicy.isNeverCleanPath(url), !ScanPolicy.isDockerNeverDeletePath(url) else { return notChecked }
        return "\(notChecked) \(removeYourself)"
    }
}
