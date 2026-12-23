import Foundation

/// What adopting would mean for one app, as far as Homebrew can say without a download.
public enum AdoptVerdict: Sendable, Equatable {
    case sameVersion(String)
    /// Homebrew skips its version check for self-updating casks, and a later upgrade replaces the app.
    case mayReplace(installed: String, homebrew: String)
    /// Same, but nothing except the file name says that the cask makes this app.
    case nameOnly(homebrew: String)
    /// Homebrew adopts any other app only when the versions match.
    case mayRefuse(installed: String, homebrew: String)
    case skipped
    /// This Homebrew could delete the app when adopting fails, or its version is unknown.
    case oldHomebrew

    public var canAdopt: Bool { self != .skipped && self != .oldHomebrew }

    public var line: String {
        switch self {
        case .sameVersion(let version): return "Same version (\(version)). Your app stays."
        case .mayReplace(let installed, let homebrew): return "You have \(installed). Homebrew may replace it with \(homebrew)."
        case .nameOnly(let homebrew): return "Matched by name only. Homebrew may replace it with \(homebrew)."
        case .mayRefuse(let installed, let homebrew): return "You have \(installed), Homebrew has \(homebrew). It may refuse."
        case .skipped: return "Skipped. Homebrew can't confirm this app."
        case .oldHomebrew: return "Update Homebrew first."
        }
    }

    /// Cask versions add a build or hash after a comma: `4.41.0,12345`.
    static func isSame(caskVersion: String, shortVersion: String, buildVersion: String) -> Bool {
        let version = mainPart(of: caskVersion)
        return !version.isEmpty && (version == shortVersion || version == buildVersion)
    }

    static func mainPart(of caskVersion: String) -> String {
        String(caskVersion.prefix { $0 != "," })
    }
}

/// Asks the local Homebrew what a cask would install, and compares it with the app on disk now.
public struct AdoptChecker: Sendable {
    private static let timeoutSeconds: TimeInterval = 30

    private let runner: BrewRunner

    public init(runner: BrewRunner = .shared) {
        self.runner = runner
    }

    /// Verdicts by cask token.
    public func verdicts(for candidates: [MigrationCandidate]) async -> [String: AdoptVerdict] {
        guard await adoptsSafely() else {
            return Dictionary(candidates.map { ($0.caskToken, .oldHomebrew) }, uniquingKeysWith: { first, _ in first })
        }
        // One unknown cask fails the whole command, so then each is asked alone.
        if let casks = try? await info(for: candidates.map(\.caskToken)) {
            return Dictionary(candidates.map { ($0.caskToken, Self.verdict(for: $0, cask: casks[$0.caskToken])) }, uniquingKeysWith: { first, _ in first })
        }
        var verdicts: [String: AdoptVerdict] = [:]
        for candidate in candidates where !Task.isCancelled {
            verdicts[candidate.caskToken] = await check(candidate)
        }
        return verdicts
    }

    public func verdict(for candidate: MigrationCandidate) async -> AdoptVerdict {
        guard await adoptsSafely() else { return .oldHomebrew }
        return await check(candidate)
    }

    private func adoptsSafely() async -> Bool {
        guard let output = try? await answer(to: ["--version"]), let version = BrewVersion(output: output) else { return false }
        return version >= .firstWithSafeAdopt
    }

    private func check(_ candidate: MigrationCandidate) async -> AdoptVerdict {
        let casks = try? await info(for: [candidate.caskToken])
        return Self.verdict(for: candidate, cask: casks?[candidate.caskToken])
    }

    private func info(for tokens: [String]) async throws -> [String: [String: Any]] {
        let output = try await answer(to: ["info", "--json=v2", "--cask"] + tokens)
        guard let root = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any],
              let casks = root["casks"] as? [[String: Any]] else { throw BrewError.unreadableOutput }
        return Dictionary(casks.compactMap { cask in (cask["token"] as? String).map { ($0, cask) } }, uniquingKeysWith: { first, _ in first })
    }

    private func answer(to arguments: [String]) async throws -> String {
        let runner = runner
        return try await BrewCleanupAction.withTimeout(seconds: Self.timeoutSeconds) { try await runner.run(arguments) }
    }

    static func verdict(for candidate: MigrationCandidate, cask: [String: Any]?) -> AdoptVerdict {
        guard let cask, let newest = cask["version"] as? String, !(cask["installed"] is String),
              cask["disabled"] as? Bool != true, let artifacts = cask["artifacts"] as? [[String: Any]],
              BrewCaskApps.installsOnlyApps(artifacts) else { return .skipped }
        let paths = BrewCaskApps(artifacts: artifacts, receipt: nil).paths
        // Homebrew would add a second copy anywhere else, and install any app of the cask that is missing.
        guard paths.contains(candidate.currentPath), paths.allSatisfy(isRealBundle) else { return .skipped }
        let app = InstalledAppCopy(url: URL(fileURLWithPath: candidate.currentPath))
        guard app.bundleID == candidate.bundleID?.lowercased() else { return .skipped }
        let homebrew = AdoptVerdict.mainPart(of: newest)
        let updatesItself = cask["auto_updates"] as? Bool == true
        if updatesItself, !AdoptableCasks.names(vendorOf: candidate.bundleID, in: cask) { return .nameOnly(homebrew: homebrew) }
        if AdoptVerdict.isSame(caskVersion: newest, shortVersion: app.shortVersion, buildVersion: app.buildVersion) {
            return .sameVersion(app.shortVersion.isEmpty ? app.buildVersion : app.shortVersion)
        }
        let installed = [app.shortVersion, app.buildVersion].first { !$0.isEmpty } ?? "an unknown version"
        return updatesItself
            ? .mayReplace(installed: installed, homebrew: homebrew)
            : .mayRefuse(installed: installed, homebrew: homebrew)
    }

    private static func isRealBundle(_ path: String) -> Bool {
        !ScanPolicy.isSymbolicLink(atPath: path)
            && FileManager.default.fileExists(atPath: path + "/Contents/Info.plist")
    }
}
