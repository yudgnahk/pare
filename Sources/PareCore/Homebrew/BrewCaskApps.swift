import Foundation

/// The apps a cask installed, from the `artifacts` of `brew info --json=v2` checked against the install receipt.
/// `brew info` describes the current cask, but `brew uninstall` follows the receipt, and the two can name different apps.
struct BrewCaskApps: Equatable {
    /// Bundle names as installed, after any rename.
    let names: [String]
    /// Absolute paths, or empty when Homebrew did not give one for every app.
    let paths: [String]
    /// True when nothing else that `brew uninstall` deletes was installed; unknown artifacts count as something else.
    let isAppsOnly: Bool
    /// True when every path is known and the receipt names the same apps.
    let isConfirmed: Bool
    /// True when the receipt or the current cask tells Homebrew to delete launch agents or daemons.
    let removesLaunchItems: Bool
    let removesLoginItems: Bool
    /// Bundle IDs, some with `*`, of the apps `brew uninstall` quits or signals wherever they are.
    let closedAppIDs: [String]
    /// True when it sends a signal, which ends an app without asking about unsaved work.
    let sendsSignals: Bool

    /// Settings, links and scripts; every other artifact is an installed file or package.
    private static let artifactsBesideApps: Set<String> = [
        "app", "target", "zap", "uninstall", "binary", "command_wrapper", "manpage",
        "bash_completion", "zsh_completion", "fish_completion", "generate_completions_from_executable",
        "preflight", "postflight", "preflight_steps", "postflight_steps",
    ]

    /// These delete none of the user's files; every other `uninstall` directive deletes files or runs a script.
    private static let directivesThatKeepFiles: Set<String> = ["quit", "signal", "launchctl", "login_item", "on_upgrade"]

    static func receiptFile(token: String, caskrooms: [String] = HomebrewCaskroom.searchPaths) -> URL? {
        caskrooms.map { URL(fileURLWithPath: $0).appending(path: "\(token)/.metadata/INSTALL_RECEIPT.json") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// What `brew uninstall` will really act on; nil when it can't be read or includes scripts it doesn't list.
    static func receiptArtifacts(token: String, caskrooms: [String] = HomebrewCaskroom.searchPaths) -> [[String: Any]]? {
        guard let file = receiptFile(token: token, caskrooms: caskrooms),
              let data = try? Data(contentsOf: file),
              let receipt = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              receipt["uninstall_flight_blocks"] as? Bool == false else { return nil }
        return receipt["uninstall_artifacts"] as? [[String: Any]]
    }

    init(artifacts: [[String: Any]]?, receipt: [[String: Any]]?) {
        var names: [String] = []
        var paths: [String] = []
        var isAppsOnly = Self.leavesOtherFilesAlone(artifacts) && Self.leavesOtherFilesAlone(receipt)
        for artifact in artifacts ?? [] {
            guard let app = artifact["app"] else { continue }
            // A renamed app is `["Telegram.app", {"target": "Telegram Desktop.app"}]`.
            let entries = app as? [Any] ?? []
            let sources = entries.compactMap { $0 as? String }
            guard let source = sources.first, sources.count == 1 else {
                names += sources.map { ($0 as NSString).lastPathComponent }
                isAppsOnly = false
                continue
            }
            let renamed = entries.compactMap { ($0 as? [String: Any])?["target"] as? String }.last
            let target = [artifact["target"] as? String, renamed].compactMap { $0 }.first { $0.hasPrefix("/") }
            names.append(((target ?? renamed ?? source) as NSString).lastPathComponent)
            if let target { paths.append(target) }
        }
        self.names = names
        let steps = Self.uninstallSteps(artifacts) + Self.uninstallSteps(receipt)
        removesLaunchItems = steps.contains { $0["launchctl"] != nil }
        removesLoginItems = steps.contains { $0["login_item"] != nil }
        let signals = steps.compactMap { $0["signal"] }.map(Self.strings(in:))
        sendsSignals = !signals.isEmpty
        // Signals come as pairs of a signal name and a bundle ID.
        let signalledIDs = signals.flatMap { list in list.indices.filter { $0 % 2 == 1 }.map { list[$0] } }
        closedAppIDs = Set(steps.compactMap { $0["quit"] }.flatMap(Self.strings(in:)) + signalledIDs).sorted()
        self.paths = paths.count == names.count ? paths : []
        self.isAppsOnly = isAppsOnly && !names.isEmpty
        isConfirmed = !self.paths.isEmpty && receipt != nil && Self.appEntries(artifacts) == Self.appEntries(receipt)
    }

    /// Homebrew runs `installer` with sudo for every `pkg`, so these always need the password.
    static func installsPackage(_ artifacts: [[String: Any]]?) -> Bool {
        (artifacts ?? []).contains { $0["pkg"] is [Any] }
    }

    static func installsOnlyApps(_ artifacts: [[String: Any]]) -> Bool {
        artifacts.allSatisfy { Set($0.keys).isSubset(of: artifactsBesideApps) }
    }

    private static func leavesOtherFilesAlone(_ artifacts: [[String: Any]]?) -> Bool {
        guard let artifacts, installsOnlyApps(artifacts) else { return false }
        return artifacts.allSatisfy { artifact in
            guard let uninstall = artifact["uninstall"] else { return true }
            guard let steps = uninstall as? [[String: Any]] else { return false }
            return steps.allSatisfy { Set($0.keys).isSubset(of: directivesThatKeepFiles) }
        }
    }

    private static func uninstallSteps(_ artifacts: [[String: Any]]?) -> [[String: Any]] {
        (artifacts ?? []).flatMap { $0["uninstall"] as? [[String: Any]] ?? [] }
    }

    /// Every string in a value that can be one string or nested lists, in order.
    private static func strings(in value: Any) -> [String] {
        (value as? String).map { [$0] } ?? (value as? [Any] ?? []).flatMap(strings(in:))
    }

    /// Source and new name of every app, in a form that can be compared.
    private static func appEntries(_ artifacts: [[String: Any]]?) -> [[String]] {
        (artifacts ?? []).compactMap { artifact -> [String]? in
            guard let app = artifact["app"] else { return nil }
            return (app as? [Any] ?? []).map { entry in
                (entry as? String) ?? "target:" + ((entry as? [String: Any])?["target"] as? String ?? "?")
            }
        }
        .sorted { $0.joined(separator: "\n") < $1.joined(separator: "\n") }
    }
}
