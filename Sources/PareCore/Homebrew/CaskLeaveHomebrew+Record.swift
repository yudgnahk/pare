import Foundation

/// How a leave reads a cask again; `brew uninstall` follows Homebrew's record of now, not the list on screen.
public struct CaskRecordReader: Sendable {
    /// Gets the listed cask; nil when Homebrew no longer lists it.
    let cask: @Sendable (BrewCask) async throws -> BrewCask?
    /// The install receipt as it is on disk; every install and upgrade writes a new one.
    let receipt: @Sendable (_ token: String) -> Data?

    public init(
        cask: @escaping @Sendable (BrewCask) async throws -> BrewCask?, receipt: @escaping @Sendable (_ token: String) -> Data?
    ) {
        (self.cask, self.receipt) = (cask, receipt)
    }

    public static let live = CaskRecordReader(
        cask: { listed in try await BrewInventory().scan().casks.first { $0.token == listed.token } },
        receipt: { token in BrewCaskApps.receiptFile(token: token).flatMap { try? Data(contentsOf: $0) } }
    )
}

/// The cask as Homebrew has it now, and the receipt that has to be the same right before `brew uninstall`.
struct ConfirmedCaskRecord {
    let cask: BrewCask
    let receipt: Data
}

extension CaskLeaveHomebrew {
    /// Reads the cask again; throws unless it is what the user saw and can still leave.
    func confirmRecord(of listed: BrewCask) async throws -> ConfirmedCaskRecord {
        // Read first, so an upgrade during the slower read shows in the comparison before `brew uninstall`.
        guard let receipt = records.receipt(listed.token) else { throw CaskLeaveError.cannotReadCask(token: listed.token) }
        let current: BrewCask?
        do {
            current = try await records.cask(listed)
        } catch {
            try Task.checkCancellation()
            throw CaskLeaveError.cannotReadCask(token: listed.token)
        }
        guard let current, Self.isSameInstall(current, listed) else { throw CaskLeaveError.caskChanged(token: listed.token) }
        guard current.canLeaveHomebrew else { throw CaskLeaveError.cannotKeepApp(token: listed.token) }
        return ConfirmedCaskRecord(cask: current, receipt: receipt)
    }

    /// The last look: nil when Homebrew installed nothing else under this token meanwhile.
    func refusalForChange(since record: ConfirmedCaskRecord) -> CaskLeaveError? {
        records.receipt(record.cask.token) == record.receipt ? nil : .caskChanged(token: record.cask.token)
    }

    private static func isSameInstall(_ current: BrewCask, _ listed: BrewCask) -> Bool {
        current.version == listed.version
            && current.installedAppNames.sorted() == listed.installedAppNames.sorted()
            && current.installedAppPaths.sorted() == listed.installedAppPaths.sorted()
    }
}
