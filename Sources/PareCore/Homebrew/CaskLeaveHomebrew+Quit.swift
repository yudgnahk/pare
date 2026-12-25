import Foundation

/// The quit step of Leave Homebrew: it ends before anything is staged or uninstalled.
extension CaskLeaveHomebrew {
    private static let settlePollNanos: UInt64 = 100_000_000
    private static let settlePolls = 20

    /// Returns only once no copy of these apps is open; otherwise throws.
    func quitOpenApps(
        at appPaths: [URL], confirmForceQuit: ForceQuitPrompt, onProgress: @Sendable (String) -> Void
    ) async throws -> [String] {
        let open = appPaths.filter { !openCopies(of: $0).isEmpty }
        guard !open.isEmpty else { return [] }
        let names = Self.names(open)
        onProgress("Asking \(names.joined(separator: ", ")) to quit…")
        let survivors = try await askToQuit(open)
        if !survivors.isEmpty {
            try await forceQuit(survivors, confirmForceQuit: confirmForceQuit, onProgress: onProgress)
        }
        try await waitUntilClosed(open)
        return ["Quit \(names.joined(separator: ", "))"]
    }

    private func askToQuit(_ apps: [URL]) async throws -> [(app: URL, ids: [ProcessID])] {
        var survivors: [(app: URL, ids: [ProcessID])] = []
        for app in apps {
            let result = await quitter.quit(openCopies(of: app).compactMap(\.processID), ofAppAt: app.path)
            try Task.checkCancellation()
            switch result {
            case .quit: continue
            case .stillRunning(let ids): survivors.append((app, ids))
            case .refused: throw CaskLeaveError.quitFirst(Self.name(app))
            }
        }
        return survivors
    }

    private func forceQuit(
        _ survivors: [(app: URL, ids: [ProcessID])], confirmForceQuit: ForceQuitPrompt, onProgress: @Sendable (String) -> Void
    ) async throws {
        let names = Self.names(survivors.map(\.app))
        let isConfirmed = await confirmForceQuit(names)
        try Task.checkCancellation()
        guard isConfirmed else { throw CaskLeaveError.forceQuitDeclined(names) }
        onProgress("Force-quitting \(names.joined(separator: ", "))…")
        for (app, ids) in survivors {
            let isGone = await quitter.forceQuit(ids, ofAppAt: app.path)
            try Task.checkCancellation()
            guard isGone else { throw CaskLeaveError.stillOpen([Self.name(app)]) }
        }
    }

    /// macOS drops an ended app from its list a moment later; one opened again stays in it.
    private func waitUntilClosed(_ apps: [URL]) async throws {
        for _ in 0..<Self.settlePolls where apps.contains(where: { !openCopies(of: $0).isEmpty }) {
            try await sleep(Self.settlePollNanos)
        }
        try Task.checkCancellation()
        let open = apps.filter { !openCopies(of: $0).isEmpty }
        guard open.isEmpty else { throw CaskLeaveError.stillOpen(Self.names(open)) }
    }

    private func openCopies(of app: URL) -> [RunningApp] {
        runningApps.runningApps().filter { running in
            guard let path = running.bundleURL?.path else { return false }
            return !Self.runningApps(among: [app], runningPaths: [path]).isEmpty
        }
    }

    /// Nil when nothing runs from any of these apps; an unreadable process list refuses.
    func refusalBeforeUninstall(of appPaths: [URL]) async -> CaskLeaveError? {
        guard let running = await runningExecutables.runningExecutablePaths() else {
            return .cannotCheckOpen(Self.names(appPaths))
        }
        let inside = running.filter { path in appPaths.contains { BundleProcessQuitter.isExecutable(path, inside: $0.path) } }
        return inside.isEmpty ? nil : .partsRunning(Set(inside.map { Self.name(URL(fileURLWithPath: $0)) }).sorted())
    }

    private static func name(_ app: URL) -> String { app.deletingPathExtension().lastPathComponent }
    private static func names(_ apps: [URL]) -> [String] { apps.map(name) }
}

/// The bundles of the open apps, standing in for a process list.
struct OpenAppExecutables: RunningExecutablesProviding {
    let apps: any RunningAppsProviding

    func runningExecutablePaths() async -> [String]? {
        apps.runningApps().compactMap { $0.bundleURL?.path }
    }
}
