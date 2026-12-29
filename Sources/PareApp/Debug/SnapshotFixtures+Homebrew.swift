#if DEBUG
import Foundation
import PareCore

/// Canned Homebrew lists and tasks; no brew process ever starts.
extension SnapshotFixtures {
    /// Answers every command with a failure, so no scene can change or read the real Homebrew.
    private struct InertBrew: ProcessRunning {
        func run(executablePath: String, arguments: [String], environment: [String: String]?) async throws -> ProcessResult {
            ProcessResult(standardOutput: "", standardError: "snapshot", exitCode: 1)
        }

        func streamLines(
            executablePath: String, arguments: [String], environment: [String: String]?
        ) -> AsyncThrowingStream<ProcessOutputLine, Error> {
            AsyncThrowingStream { $0.finish(throwing: ProcessRunnerError.nonZeroExit(exitCode: 1, stderr: "snapshot")) }
        }
    }

    private static let listDate = Date(timeIntervalSince1970: 1_797_000_000)

    /// Loaded already, so opening the screen reads nothing.
    @MainActor static func makeHomebrewModel() -> HomebrewManagerViewModel {
        let runner = BrewRunner(brewPath: root + "/bin/brew", processRunner: InertBrew())
        let updater = BrewCatalogUpdater(runner: runner, cacheDirectory: URL(fileURLWithPath: root + "/Homebrew"))
        let model = HomebrewManagerViewModel(runner: runner, activity: HomebrewActivity(), updater: updater)
        model.applySnapshot(
            state: BrewState(formulae: brewFormulae, casks: brewCasks, outdated: brewOutdated),
            candidates: brewCandidates, listDate: listDate
        )
        return model
    }

    private static let brewFormulae: [BrewFormula] = [
        formula("imagemagick", "Tools and libraries to manipulate images", "7.1.2", megabytes: 61),
        formula("pandoc", "Swiss-army knife of markup format conversion", "3.8", megabytes: 214),
        formula("cmake", "Cross-platform make", "4.1.0", megabytes: 74),
        formula("nginx", "HTTP(S) server and reverse proxy", "1.29.1", megabytes: 3, pinned: true),
        formula("wget", "Internet file retriever", "1.25.0", megabytes: 5),
        formula("jq", "Lightweight and flexible command-line JSON processor", "1.8.1", megabytes: 1),
    ]

    private static func formula(_ name: String, _ desc: String, _ version: String, megabytes: Int64, pinned: Bool = false) -> BrewFormula {
        BrewFormula(
            name: name, desc: desc, version: version, installedOnRequest: true, pinned: pinned,
            installDate: listDate, dependencies: [], sizeBytes: megabytes * 1_048_576
        )
    }

    static let brewCasks: [BrewCask] = [
        cask("firefox", "161.0", app: "Firefox.app", autoUpdates: true, lastUsed: listDate),
        cask("vlc", "3.0.23", app: "VLC.app", lastUsed: nil),
        cask("audacity", "3.7.5", app: "Audacity.app", lastUsed: listDate),
        cask("keka", "1.6.0", app: "Keka.app", autoUpdates: true, lastUsed: listDate, isOrphaned: true),
        cask("blender", "4.5.1", app: "Blender.app", lastUsed: nil, isOrphaned: true, leftovers: ["4.5.1.upgrading"]),
        cask("rectangle", "0.91", app: "Rectangle.app", lastUsed: nil, isOrphaned: true, hasLoginItem: true),
        cask("dbeaver-community", "26.2.0", app: "DBeaver.app", lastUsed: nil, isOrphaned: true, closes: ["org.jkiss.dbeaver.core.product"]),
    ]

    /// One of each kind: known, steps Pare can't read, record only, gone with signals.
    static var brewUninstallBatch: [BrewCask] {
        let unknown = BrewCask(
            token: "harbor-vpn", version: "5.2.1", autoUpdates: false, installedAppNames: ["Harbor VPN.app"],
            installDate: listDate, installedAppPaths: [root + "/Applications/Harbor VPN.app"],
            removesLaunchItems: true, closedAppIDs: ["com.northwind.harbor"]
        )
        return [brewCasks[1], unknown, brewCasks[5], brewCasks[6]]
    }

    private static func cask(
        _ token: String, _ version: String, app: String, autoUpdates: Bool = false, lastUsed: Date?, isOrphaned: Bool = false,
        leftovers: Set<String> = [], closes: [String] = [], hasLoginItem: Bool = false
    ) -> BrewCask {
        BrewCask(
            token: token, version: version, autoUpdates: autoUpdates, installedAppNames: [app], installDate: listDate,
            lastUsed: lastUsed, isOrphaned: isOrphaned, installedAppPaths: [root + "/Applications/" + app], canLeaveHomebrew: !isOrphaned,
            removesLaunchItems: !closes.isEmpty, removesLoginItems: hasLoginItem, closedAppIDs: closes,
            sendsSignals: !closes.isEmpty, upgradeLeftovers: leftovers
        )
    }

    static let brewOutdated: [BrewOutdatedPackage] = [
        outdated("cmake", "4.1.0", "4.2.1", isFormula: true),
        outdated("nginx", "1.29.1", "1.29.4", isFormula: true, pinned: true),
        outdated("wget", "1.25.0", "1.26.0", isFormula: true),
        outdated("audacity", "3.7.5", "3.8.0"),
        outdated("firefox", "161.0", "162.0.2", isAutoUpdate: true),
        outdated("vlc", "3.0.23", "3.0.24", isAutoUpdate: true),
    ]

    /// Two casks that install a `pkg`; the second updates itself.
    static let brewPasswordCasks: [BrewOutdatedPackage] = [
        outdated("harbor-vpn", "5.2.1", "5.3.0", needsPassword: true),
        outdated("northwind-office", "16.80", "16.84.2", isAutoUpdate: true, needsPassword: true),
    ]

    private static func outdated(
        _ name: String, _ installed: String, _ current: String, isFormula: Bool = false, pinned: Bool = false, isAutoUpdate: Bool = false,
        needsPassword: Bool = false
    ) -> BrewOutdatedPackage {
        BrewOutdatedPackage(
            name: name, installedVersions: [installed], currentVersion: current,
            pinned: pinned, isAutoUpdate: isAutoUpdate, isFormula: isFormula, needsPassword: needsPassword
        )
    }

    static let brewCandidates: [MigrationCandidate] = [
        candidate("Inkscape", "inkscape", "org.inkscape.Inkscape"),
        candidate("LibreOffice", "libreoffice", "org.libreoffice.script"),
        candidate("Thunderbird", "thunderbird", "org.mozilla.thunderbird"),
        candidate("Transmission", "transmission", "org.m0k.transmission"),
        candidate("Wave", "wave", "com.example.wave"),
    ]

    private static func candidate(_ app: String, _ token: String, _ bundleID: String) -> MigrationCandidate {
        MigrationCandidate(caskToken: token, appName: app, bundleID: bundleID, currentPath: "/Applications/\(app).app")
    }

    static let brewVerdicts: [String: AdoptVerdict] = [
        "inkscape": .sameVersion("1.4.3"),
        "libreoffice": .mayRefuse(installed: "25.8.1", homebrew: "26.2.0"),
        "thunderbird": .mayReplace(installed: "150.0", homebrew: "152.0.1"),
        "transmission": .skipped,
        "wave": .nameOnly(homebrew: "0.12.1"),
    ]
}
#endif
