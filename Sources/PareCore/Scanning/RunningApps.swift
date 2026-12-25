import AppKit
import Foundation

/// An app the user session shows as running.
public struct RunningApp: Sendable, Equatable {
    /// Nil for a bundle without one: it matches no ID, but its `bundleURL` still says it runs.
    public let bundleIdentifier: String?
    public let name: String
    public let bundleURL: URL?

    public init(bundleIdentifier: String?, name: String, bundleURL: URL? = nil) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
        self.bundleURL = bundleURL
    }
}

/// Apps only, and it cannot answer "unknown": a gate that must refuse then needs `RunningExecutablesProviding`.
public protocol RunningAppsProviding: Sendable {
    func runningApps() -> [RunningApp]
}

public struct WorkspaceRunningAppsProvider: RunningAppsProviding {
    public init() {}

    public func runningApps() -> [RunningApp] {
        NSWorkspace.shared.runningApplications.map { app in
            Self.app(bundleIdentifier: app.bundleIdentifier, localizedName: app.localizedName, bundleURL: app.bundleURL)
        }
    }

    static func app(bundleIdentifier: String?, localizedName: String?, bundleURL: URL?) -> RunningApp {
        RunningApp(
            bundleIdentifier: bundleIdentifier,
            name: localizedName ?? bundleIdentifier ?? bundleURL?.lastPathComponent ?? "",
            bundleURL: bundleURL
        )
    }
}
