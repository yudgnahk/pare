import Foundation

public enum MaintenanceError: Error, LocalizedError {
    case unknownAction(String)
    case executableNotFound(String)
    case toolNotConfirmed(String)
    case dockerContextNotLocal
    case nonZeroExit(Int32, String)
    case timedOut(String)

    public var errorDescription: String? {
        switch self {
        case .unknownAction(let id):
            return "Unknown maintenance action: \(id)"
        case .executableNotFound(let path):
            return "Executable not found: \(path)"
        case .toolNotConfirmed(let name):
            return "Confirm \(name) in Settings first."
        case .dockerContextNotLocal:
            return "The Docker context changed or is not local; reopen Maintenance."
        case .nonZeroExit(let code, let stderr):
            return stderr.isEmpty
                ? "Process exited with code \(code)"
                : "Process exited with code \(code): \(stderr)"
        case .timedOut(let command):
            return "Stopped, because it took too long: \(command)"
        }
    }
}

/// The only Docker target Pare prunes: the current context, on a local `unix://` socket.
public struct LocalDockerEndpoint: Sendable, Equatable {
    public let context: String
    public let host: String

    public init(context: String, host: String) {
        self.context = context
        self.host = host
    }
}

public struct MaintenanceRunner: Sendable {
    public static let shared = MaintenanceRunner()

    private let processRunner: any ProcessRunning
    private let homeDirectory: URL
    private let freeSpace: any VolumeFreeSpaceProviding
    private let runningApps: any RunningAppsProviding
    private let toolRegistry: ConfirmedToolRegistry
    private let boundedRunner: any BoundedCommandRunning
    private let baseEnvironment: [String: String]
    private let glitchFixer: GlitchFixer

    public init(
        processRunner: any ProcessRunning = SystemProcessRunner(),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        freeSpace: any VolumeFreeSpaceProviding = SystemVolumeFreeSpace(),
        runningApps: any RunningAppsProviding = WorkspaceRunningAppsProvider(),
        toolRegistry: ConfirmedToolRegistry = .shared,
        boundedRunner: any BoundedCommandRunning = ToolCommandRunner(),
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        processes: any ProcessSnapshotProviding = LibprocProcessSnapshotProvider(),
        glitchTiming: GlitchFixTiming = GlitchFixTiming()
    ) {
        self.processRunner = processRunner
        self.homeDirectory = homeDirectory
        self.freeSpace = freeSpace
        self.runningApps = runningApps
        self.toolRegistry = toolRegistry
        self.boundedRunner = boundedRunner
        self.baseEnvironment = baseEnvironment
        glitchFixer = GlitchFixer(processRunner: processRunner, processes: processes, timing: glitchTiming)
    }

    // MARK: - Docker availability

    /// Reads the context store only: no daemon dial, so neither ssh nor a plugin runs.
    static let dockerContextArguments = ["context", "inspect", "--format", "{{.Name}} {{.Endpoints.docker.Host}}"]
    /// `docker info` would list, and so execute, every installed plugin; `version` runs none.
    static let dockerVersionArguments = ["version", "--format", "{{.Server.Version}}"]

    /// `DOCKER_BUILDKIT=0` keeps the CLI from forwarding to the buildx plugin; a pin overrides any other context.
    func dockerEnvironment(pinnedTo endpoint: LocalDockerEndpoint? = nil) -> [String: String] {
        var environment = ToolSpawnEnvironment.sanitized(baseEnvironment)
        environment["DOCKER_BUILDKIT"] = "0"
        if let endpoint {
            environment["DOCKER_HOST"] = endpoint.host
            environment["DOCKER_CONTEXT"] = nil
        }
        return environment
    }

    /// The current context if it is a local socket; nil for ssh, tcp, a failed lookup or a timeout.
    private func currentLocalEndpoint(docker: URL) async -> LocalDockerEndpoint? {
        guard let result = await boundedRunner.run(
            executable: docker,
            arguments: Self.dockerContextArguments,
            exactEnvironment: dockerEnvironment()
        ), result.exitCode == 0, let output = String(data: result.stdout, encoding: .utf8) else { return nil }
        return Self.localEndpoint(fromContextInspect: output)
    }

    /// Context names cannot contain spaces, so the first space ends the name.
    static func localEndpoint(fromContextInspect output: String) -> LocalDockerEndpoint? {
        let line = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.contains("\n"), let space = line.firstIndex(of: " ") else { return nil }
        let context = String(line[..<space])
        let host = String(line[line.index(after: space)...])
        guard !context.isEmpty, host.hasPrefix("unix:///") else { return nil }
        return LocalDockerEndpoint(context: context, host: host)
    }

    /// The local context whose daemon answers, or nil; Docker actions are offered only then.
    public func localDockerEndpoint() async -> LocalDockerEndpoint? {
        guard let docker = await toolRegistry.launchURL(for: .docker),
              let endpoint = await currentLocalEndpoint(docker: docker),
              let version = await boundedRunner.run(
                  executable: docker,
                  arguments: Self.dockerVersionArguments,
                  exactEnvironment: dockerEnvironment(pinnedTo: endpoint)
              ), version.exitCode == 0 else { return nil }
        return endpoint
    }

    /// Output of a read-only docker command on the current local context; nil unless docker is confirmed and the context local.
    func localDockerOutput(_ arguments: [String]) async -> String? {
        guard let docker = await toolRegistry.launchURL(for: .docker),
              let endpoint = await currentLocalEndpoint(docker: docker),
              let result = await boundedRunner.run(
                  executable: docker,
                  arguments: arguments,
                  exactEnvironment: dockerEnvironment(pinnedTo: endpoint)
              ), result.exitCode == 0 else { return nil }
        return String(data: result.stdout, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Dispatch

    /// Docker actions need the endpoint the user confirmed and run only while it is still the current context.
    public func run(action: MaintenanceAction, docker endpoint: LocalDockerEndpoint? = nil) -> AsyncThrowingStream<MaintenanceEvent, Error> {
        switch action.id {
        case MaintenanceCatalog.restartFinder.id:
            return runRestartFinder()
        case MaintenanceCatalog.restartNotificationCenter.id:
            return runGlitchFix { try await $0.restart(.notificationCenter, log: $1) }
        case MaintenanceCatalog.restartUniversalClipboard.id:
            return runGlitchFix { try await $0.restart(.universalClipboard, log: $1) }
        case MaintenanceCatalog.restartInputMenu.id:
            return runGlitchFix { try await $0.restart(.inputMenu, log: $1) }
        case MaintenanceCatalog.resetQuickLook.id:
            return runGlitchFix { try await $0.resetQuickLook(log: $1) }
        case MaintenanceCatalog.vacuumDatabases.id:
            return runVacuumDatabases()
        case MaintenanceCatalog.dockerPrune.id:
            return runDockerPrune(expected: endpoint)
        default:
            return AsyncThrowingStream { $0.finish(throwing: MaintenanceError.unknownAction(action.id)) }
        }
    }

    // MARK: - Action implementations

    private func runRestartFinder() -> AsyncThrowingStream<MaintenanceEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                continuation.yield(.output("→ Restarting Finder…"))
                do {
                    for try await line in shellStream("/usr/bin/killall", ["Finder"]) where !line.isEmpty {
                        continuation.yield(.output(line))
                    }
                    continuation.yield(.finished(.done))
                    continuation.finish()
                } catch MaintenanceError.nonZeroExit(_, let stderr) where stderr.contains(Self.killallNoMatch) {
                    continuation.yield(.finished(.nothingDone("Finder is not running.")))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    private func runGlitchFix(
        _ fix: @escaping @Sendable (GlitchFixer, @escaping @Sendable (String) -> Void) async throws -> MaintenanceOutcome
    ) -> AsyncThrowingStream<MaintenanceEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    let outcome = try await fix(glitchFixer) { continuation.yield(.output($0)) }
                    continuation.yield(.finished(outcome))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// `killall` prints this and exits 1 when none of the names runs.
    static let killallNoMatch = "No matching processes"

    private func runVacuumDatabases() -> AsyncThrowingStream<MaintenanceEvent, Error> {
        let vacuum = SQLiteVacuumRunner(processRunner: processRunner, freeSpace: freeSpace, runningApps: runningApps)
        let homeDirectory = homeDirectory
        return AsyncThrowingStream { continuation in
            Task {
                let sqlite3 = SQLiteVacuumRunner.defaultSQLite3Path
                guard FileManager.default.fileExists(atPath: sqlite3) else {
                    continuation.finish(throwing: MaintenanceError.executableNotFound(sqlite3))
                    return
                }
                let found = Self.vacuumTargets(homeDirectory: homeDirectory)
                let blocked = found.unreadable.map { SQLiteVacuumResult(name: $0, status: .noAccess) }
                blocked.forEach { continuation.yield(.output("⚠ No access to \($0.name)'s data")) }
                let results = await vacuum.vacuum(found.targets) { continuation.yield(.output($0)) }
                continuation.yield(.finished(SQLiteVacuumResult.outcome(of: blocked + results)))
                continuation.finish()
            }
        }
    }

    /// Mail's envelope index (any `V*` version) and Safari history, plus the apps whose folder macOS would not list.
    /// Messages' `chat.db` is never included: a system daemon keeps it open even when Messages is quit.
    static func vacuumTargets(homeDirectory home: URL) -> (targets: [SQLiteVacuumTarget], unreadable: [String]) {
        let mailFolder = home.appending(path: "Library/Mail")
        let safariFolder = home.appending(path: "Library/Safari")
        let mail = names(in: mailFolder)
        let safari = names(in: safariFolder)
        let envelopes = (mail ?? [])
            .filter { $0.hasPrefix("V") }
            .map { mailFolder.appending(path: "\($0)/MailData/Envelope Index").path }
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map {
                SQLiteVacuumTarget(
                    label: "Mail Envelope Index", path: $0, ownerBundleIdentifier: "com.apple.mail", ownerName: "Mail"
                )
            }
        let histories = (safari ?? [])
            .filter { $0 == "History.db" }
            .map {
                SQLiteVacuumTarget(
                    label: "Safari History", path: safariFolder.appending(path: $0).path,
                    ownerBundleIdentifier: "com.apple.Safari", ownerName: "Safari"
                )
            }
        return (envelopes + histories, (mail == nil ? ["Mail"] : []) + (safari == nil ? ["Safari"] : []))
    }

    /// Sorted names in a folder, empty when it does not exist, nil when it cannot be listed (no Full Disk Access).
    private static func names(in folder: URL) -> [String]? {
        do {
            return try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        } catch CocoaError.fileReadNoSuchFile {
            return []
        } catch {
            return nil
        }
    }

    /// Docker prune arguments. **Must never include `--volumes`** — volumes hold user
    /// databases and app data. Do not add volume flags here.
    static let dockerSystemPruneArguments: [String] = ["system", "prune", "-f"]

    /// Docker removed nothing: no "Deleted …" section and a zero total. Any other wording counts as done.
    static func pruneRemovedNothing(_ output: [String]) -> Bool {
        output.contains { $0.trimmingCharacters(in: .whitespaces) == "Total reclaimed space: 0B" }
            && !output.contains { $0.hasPrefix("Deleted") }
    }

    private func runDockerPrune(expected: LocalDockerEndpoint?) -> AsyncThrowingStream<MaintenanceEvent, Error> {
        // Belt-and-suspenders: refuse if args ever gain a volumes flag.
        let args = Self.dockerSystemPruneArguments
        precondition(
            !args.contains(where: { $0 == "--volumes" || $0 == "-v" }),
            "Docker prune must never pass --volumes"
        )
        return AsyncThrowingStream { continuation in
            Task {
                guard let docker = await toolRegistry.launchURL(for: .docker) else {
                    continuation.finish(throwing: MaintenanceError.toolNotConfirmed("docker"))
                    return
                }
                guard let expected, await currentLocalEndpoint(docker: docker) == expected else {
                    continuation.finish(throwing: MaintenanceError.dockerContextNotLocal)
                    return
                }
                continuation.yield(.output("→ Running docker system prune -f on context \(expected.context) (volumes NOT removed)…"))
                let stream = shellStream(docker.path, args, environment: dockerEnvironment(pinnedTo: expected))
                do {
                    var output: [String] = []
                    for try await line in stream {
                        output.append(line)
                        continuation.yield(.output(line))
                    }
                    let nothing = Self.pruneRemovedNothing(output)
                    continuation.yield(.finished(nothing ? .nothingDone("Docker had nothing to remove.") : .done))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    // MARK: - Private helpers

    /// Runs an executable and streams stdout lines through the injected runner.
    /// stderr is collected by the runner and surfaced on a non-zero exit.
    private func shellStream(
        _ executable: String,
        _ args: [String],
        environment: [String: String]? = nil
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    let lines = processRunner.streamLines(
                        executablePath: executable,
                        arguments: args,
                        environment: environment
                    )
                    for try await line in lines {
                        if case .stdout(let text) = line {
                            continuation.yield(text)
                        }
                    }
                    continuation.finish()
                } catch let error as ProcessRunnerError {
                    switch error {
                    case .executableNotFound(let path):
                        continuation.finish(throwing: MaintenanceError.executableNotFound(path))
                    case .nonZeroExit(let code, let stderr):
                        continuation.finish(throwing: MaintenanceError.nonZeroExit(code, stderr))
                    }
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }
}
