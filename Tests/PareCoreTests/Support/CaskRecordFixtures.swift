import Foundation
@testable import PareCore

extension CaskRecordReader {
    /// Homebrew still has what the list showed.
    static let unchanged = CaskRecordReader(cask: { $0 }, receipt: { _ in Data("receipt".utf8) })
}
