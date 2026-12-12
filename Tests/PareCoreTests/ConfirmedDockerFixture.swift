import Foundation
@testable import PareCore

/// A registry whose only confirmed tool is a copy of `/usr/bin/env` named `docker`, first on its search path.
final class ConfirmedDockerFixture {
    let root: URL
    let docker: String
    let registry: ConfirmedToolRegistry

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "pare-docker-\(UUID().uuidString)")
        let bin = root.appending(path: "bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let url = bin.appending(path: "docker")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/env"), to: url)
        let vetted = try ToolVetting.vet(path: url.path, for: .docker).get()
        docker = vetted.path
        let environment = ["PATH": bin.path]
        registry = ConfirmedToolRegistry(
            store: InMemoryConfirmedToolStore([.docker: vetted]),
            searchEnvironment: { environment }
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }
}

/// Answers bounded commands by their first argument and records every call; an unscripted command times out (nil).
final class StubBoundedRunner: BoundedCommandRunning, @unchecked Sendable {
    struct Call: Equatable {
        let executable: String
        let arguments: [String]
        let environment: [String: String]
    }

    private let lock = NSLock()
    private var recorded: [Call] = []
    private let replies: [String: (exitCode: Int32, stdout: String)]

    init(replies: [String: (exitCode: Int32, stdout: String)]) {
        self.replies = replies
    }

    /// A current context `context` at `host` whose daemon answers `docker version` when `daemonUp`.
    static func context(
        _ context: String = "desktop-linux",
        host: String = "unix:///Users/u/.docker/run/docker.sock",
        daemonUp: Bool = true
    ) -> StubBoundedRunner {
        StubBoundedRunner(replies: [
            "context": (0, "\(context) \(host)\n"),
            "version": (daemonUp ? 0 : 1, daemonUp ? "29.1.0\n" : ""),
        ])
    }

    var calls: [Call] { lock.withLock { recorded } }

    func run(executable: URL, arguments: [String], exactEnvironment: [String: String]) async -> (exitCode: Int32, stdout: Data)? {
        lock.withLock { recorded.append(Call(executable: executable.path, arguments: arguments, environment: exactEnvironment)) }
        guard let reply = replies[arguments.first ?? ""] else { return nil }
        return (reply.exitCode, Data(reply.stdout.utf8))
    }
}
