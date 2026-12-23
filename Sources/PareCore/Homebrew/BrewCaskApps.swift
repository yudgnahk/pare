import Foundation

/// The apps a cask installed, read from the `artifacts` of `brew info --json=v2`.
struct BrewCaskApps: Equatable {
    /// Bundle names as installed, after any rename.
    let names: [String]
    /// Absolute paths, or empty when Homebrew did not give one for every app.
    let paths: [String]
    /// True when nothing else that `brew uninstall` deletes was installed; unknown artifacts count as something else.
    let isAppsOnly: Bool

    /// Settings, links and scripts; every other artifact is an installed file or package.
    private static let artifactsBesideApps: Set<String> = [
        "app", "target", "zap", "uninstall", "binary", "command_wrapper", "manpage",
        "bash_completion", "zsh_completion", "fish_completion", "generate_completions_from_executable",
        "preflight", "postflight", "uninstall_preflight", "uninstall_postflight", "preflight_steps", "postflight_steps",
    ]

    init(artifacts: [[String: Any]]?) {
        var names: [String] = []
        var paths: [String] = []
        var isAppsOnly = artifacts != nil
        for artifact in artifacts ?? [] {
            if !Set(artifact.keys).isSubset(of: Self.artifactsBesideApps) { isAppsOnly = false }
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
        self.paths = paths.count == names.count ? paths : []
        self.isAppsOnly = isAppsOnly && !names.isEmpty
    }
}
