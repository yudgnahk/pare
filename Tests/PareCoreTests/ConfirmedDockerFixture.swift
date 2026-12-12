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
