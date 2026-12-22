import Foundation

public enum MaintenanceError: Error, LocalizedError {
    case unknownAction(String)
    case executableNotFound(String)
    case toolNotConfirmed(String)
    case dockerContextNotLocal
    case nonZeroExit(Int32, String)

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

/// Executes maintenance actions and streams output lines as they arrive.
/// Subprocess execution goes through an injected `ProcessRunning` seam
/// (real `SystemProcessRunner` by default; tests inject a stub).
public struct MaintenanceRunner: Sendable {
    public static let shared = MaintenanceRunner()

    private let processRunner: any ProcessRunning
    private let homeDirectory: URL
    private let freeSpace: any FreeSpaceProviding
    private let runningApps: any RunningAppChecking
    private let toolRegistry: ConfirmedToolRegistry
    private let boundedRunner: any BoundedCommandRunning
    private let baseEnvironment: [String: String]

    public init(
        processRunner: any ProcessRunning = SystemProcessRunner(),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        freeSpace: any FreeSpaceProviding = StatfsFreeSpace(),
        runningApps: any RunningAppChecking = WorkspaceRunningApps(),
        toolRegistry: ConfirmedToolRegistry = .shared,
        boundedRunner: any BoundedCommandRunning = ToolCommandRunner(),
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.processRunner = processRunner
        self.homeDirectory = homeDirectory
        self.freeSpace = freeSpace
        self.runningApps = runningApps
        self.toolRegistry = toolRegistry
        self.boundedRunner = boundedRunner
        self.baseEnvironment = baseEnvironment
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
    public func run(action: MaintenanceAction, docker endpoint: LocalDockerEndpoint? = nil) -> AsyncThrowingStream<String, Error> {
        switch action.id {
        case MaintenanceCatalog.flushDNS.id:
            return runFlushDNS()
        case MaintenanceCatalog.restartFinder.id:
            return runRestartFinder()
        case MaintenanceCatalog.vacuumDatabases.id:
            return runVacuumDatabases()
        case MaintenanceCatalog.dockerPrune.id:
            return runDockerPrune(expected: endpoint)
        default:
            return AsyncThrowingStream { $0.finish(throwing: MaintenanceError.unknownAction(action.id)) }
        }
    }

    // MARK: - Action implementations

    // mDNSResponder runs as root, so `killall -HUP` fails (exit 1) without admin rights.
    private func runFlushDNS() -> AsyncThrowingStream<String, Error> {
        sequence([
            Step(label: "Clearing directory service cache…",
                 executable: "/usr/bin/dscacheutil", args: ["-flushcache"]),
        ], doneMessage: "Directory cache cleared. The system resolver needs admin rights and was not flushed.")
    }

    private func runRestartFinder() -> AsyncThrowingStream<String, Error> {
        sequence([
            Step(label: "Restarting Finder…",
                 executable: "/usr/bin/killall", args: ["Finder"]),
        ], doneMessage: "Finder restarted. It will relaunch automatically.")
    }

    private func runVacuumDatabases() -> AsyncThrowingStream<String, Error> {
        let vacuum = SQLiteVacuumRunner(processRunner: processRunner, freeSpace: freeSpace, runningApps: runningApps)
        let targets = Self.vacuumTargets(homeDirectory: homeDirectory)
        return AsyncThrowingStream { continuation in
            Task {
                let sqlite3 = SQLiteVacuumRunner.defaultSQLite3Path
                guard FileManager.default.fileExists(atPath: sqlite3) else {
                    continuation.finish(throwing: MaintenanceError.executableNotFound(sqlite3))
                    return
                }
                guard !targets.isEmpty else {
                    continuation.yield("No databases found.")
                    continuation.finish()
                    return
                }
                await vacuum.vacuum(targets) { continuation.yield($0) }
                continuation.yield("Vacuum complete.")
                continuation.finish()
            }
        }
    }

    /// Mail's envelope index (any `V*` version) and Safari history. Messages' `chat.db` is never
    /// included: a system daemon keeps it open even when Messages is quit.
    static func vacuumTargets(homeDirectory home: URL) -> [SQLiteVacuumTarget] {
        var targets: [SQLiteVacuumTarget] = []
        let mailBase = home.appending(path: "Library/Mail")
        let versionDirs = (try? FileManager.default.contentsOfDirectory(
            at: mailBase,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        for versionDir in versionDirs.sorted(by: { $0.path < $1.path }) where versionDir.lastPathComponent.hasPrefix("V") {
            let envelope = versionDir.appending(path: "MailData/Envelope Index")
            if FileManager.default.fileExists(atPath: envelope.path) {
                targets.append(SQLiteVacuumTarget(
                    label: "Mail Envelope Index",
                    path: envelope.path,
                    ownerBundleIdentifier: "com.apple.mail",
                    ownerName: "Mail"
                ))
            }
        }
        let safariHistory = home.appending(path: "Library/Safari/History.db")
        if FileManager.default.fileExists(atPath: safariHistory.path) {
            targets.append(SQLiteVacuumTarget(
                label: "Safari History",
                path: safariHistory.path,
                ownerBundleIdentifier: "com.apple.Safari",
                ownerName: "Safari"
            ))
        }
        return targets
    }

    /// Docker prune arguments. **Must never include `--volumes`** — volumes hold user
    /// databases and app data. Do not add volume flags here.
    static let dockerSystemPruneArguments: [String] = ["system", "prune", "-f"]

    private func runDockerPrune(expected: LocalDockerEndpoint?) -> AsyncThrowingStream<String, Error> {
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
                continuation.yield("→ Running docker system prune -f on context \(expected.context) (volumes NOT removed)…")
                continuation.yield("  Note: only unused Docker objects; named volumes are preserved.")
                let stream = shellStream(docker.path, args, environment: dockerEnvironment(pinnedTo: expected))
                do {
                    for try await line in stream {
                        continuation.yield(line)
                    }
                    continuation.yield("Docker prune complete (volumes preserved).")
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    // MARK: - Private helpers

    private struct Step {
        let label: String
        let executable: String
        let args: [String]
    }

    /// Runs a sequence of shell steps, yielding the step label before each,
    /// then a final done message. Any step failure aborts the sequence.
    private func sequence(
        _ steps: [Step],
        doneMessage: String
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            Task {
                for step in steps {
                    continuation.yield("→ \(step.label)")
                    let stream = shellStream(step.executable, step.args)
                    do {
                        for try await line in stream where !line.isEmpty {
                            continuation.yield(line)
                        }
                    } catch {
                        continuation.finish(throwing: error)
                        return
                    }
                }
                continuation.yield("✓ \(doneMessage)")
                continuation.finish()
            }
        }
    }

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
