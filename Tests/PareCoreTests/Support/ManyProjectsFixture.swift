import Darwin
import Foundation
@testable import PareCore

/// Many idle projects under one root: a manifest, a lockfile, sources in nested folders and a small `node_modules`.
struct ManyProjectsFixture: Sendable {
    static let lockfile = "package-lock.json"
    private static let filesPerFolder = 10
    private static let dependencyFiles = 8

    /// The registered project root that holds every project.
    let folder: URL
    let projects: [URL]
    let sourceFileCount: Int
    /// Date of every file, in whole seconds.
    let idleSince: Date

    var dependencies: [URL] { projects.map { $0.appending(path: "node_modules") } }

    init(in root: URL, count: Int, idleDays: Double, sourceFiles: (Int) -> Int) throws {
        folder = root.appending(path: "projects")
        idleSince = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - idleDays * .day).rounded(.down))
        projects = (0..<count).map { [folder] in folder.appending(path: "project-\($0)") }
        var written = 0
        for (index, project) in projects.enumerated() {
            let files = sourceFiles(index)
            try Self.makeProject(project, sourceFiles: files, modified: idleSince)
            written += files
        }
        sourceFileCount = written
    }

    func finding(for dependency: URL) -> ScanFinding {
        ScanFinding(category: .projectArtifacts, riskLevel: .review, reason: "Test", path: dependency.path,
                    sizeBytes: 2_000_000, lastUsed: idleSince, confidence: 0.8)
    }

    private static func makeProject(_ project: URL, sourceFiles: Int, modified: Date) throws {
        let modules = project.path + "/node_modules/pkg"
        try FileManager.default.createDirectory(atPath: modules, withIntermediateDirectories: true)
        for name in ["package.json", lockfile] { try makeFile(project.path + "/" + name, modified: modified) }
        for index in 0..<dependencyFiles { try makeFile(modules + "/part-\(index).js", modified: modified) }
        for start in stride(from: 0, to: sourceFiles, by: filesPerFolder) {
            let number = start / filesPerFolder
            let folder = project.path + "/src/area-\(number / filesPerFolder)/part-\(number)"
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            for index in start..<min(start + filesPerFolder, sourceFiles) {
                try makeFile(folder + "/file-\(index).txt", modified: modified)
            }
        }
    }

    /// Plain system calls: the fixture writes tens of thousands of files.
    static func makeFile(_ path: String, modified: Date) throws {
        let descriptor = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        let time = timeval(tv_sec: Int(modified.timeIntervalSince1970), tv_usec: 0)
        guard futimes(descriptor, [time, time]) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}

/// Moves items into a temp folder under new names and remembers where each came from.
final class ManyProjectsTrash: @unchecked Sendable {
    private let folder: URL
    private let lock = NSLock()
    private var paths: [String] = []

    init(folder: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    var taken: [String] { lock.withLock { paths } }

    func take(_ url: URL) throws -> URL {
        let destination = folder.appending(path: UUID().uuidString)
        try FileManager.default.moveItem(at: url, to: destination)
        lock.withLock { paths.append(url.path) }
        return destination
    }
}

/// Moves on by `step` at every read, so the number of reads decides when a budget is spent.
final class ManyProjectsClock: @unchecked Sendable {
    private let start: Date
    private let step: TimeInterval
    private let lock = NSLock()
    private var reads = 0

    init(start: Date = Date(), step: TimeInterval) {
        self.start = start
        self.step = step
    }

    func now() -> Date {
        lock.withLock {
            reads += 1
            return start.addingTimeInterval(Double(reads) * step)
        }
    }
}

/// Real git for the folders of a few repositories; every other folder has none, without asking.
final class SampledGitInspector: GitArtifactInspecting, @unchecked Sendable {
    private let repositoryFolders: Set<String>
    private let lock = NSLock()
    private var elapsed: TimeInterval = 0
    private var answers: [String: GitArtifactStatus] = [:]

    init(repositoryFolders: Set<String>) {
        self.repositoryFolders = repositoryFolders
    }

    var seconds: TimeInterval { lock.withLock { elapsed } }
    /// What git said about the repository folders.
    var gitAnswers: [String: GitArtifactStatus] { lock.withLock { answers } }

    func statuses(for directories: [URL]) async -> [String: GitArtifactStatus] {
        let asked = directories.filter { repositoryFolders.contains($0.path) }
        let started = Date()
        let real = await SystemGitArtifactInspector().statuses(for: asked)
        let spent = Date().timeIntervalSince(started)
        lock.withLock {
            elapsed += spent
            answers.merge(real) { _, new in new }
        }
        let others = directories.filter { !repositoryFolders.contains($0.path) }
        return real.merging(others.map { ($0.path, .notInRepository) }) { first, _ in first }
    }
}
