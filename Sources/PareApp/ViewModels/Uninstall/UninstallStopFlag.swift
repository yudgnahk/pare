import Foundation

/// Set on the main actor by Stop, read by the runner between two apps.
final class UninstallStopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }

    func set() { lock.withLock { value = true } }
}
