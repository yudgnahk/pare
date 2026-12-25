import Darwin
import Foundation

/// Follows a path link by link with `lstat`, because resolving it through a cloud-only folder would download that folder.
struct PathWalk {
    enum End: Equatable {
        case exists(String)
        /// `parent` is the nearest folder that exists; `rest` starts with the first missing name.
        case missing(parent: [String], rest: [String])
        /// A loop, a cloud-only folder or something Pare may not look at.
        case unknown
    }

    /// Longer chains are loops or broken.
    private static let maximumHops = 16

    let end: End
    /// The path and every link target on the way, before their own links are followed.
    let passed: [String]

    static func follow(_ path: String) -> PathWalk {
        guard path.hasPrefix("/") else { return PathWalk(end: .unknown, passed: [path]) }
        var passed = [path]
        var current: [String] = []
        var pending = names(in: path)
        while let name = pending.first {
            pending = Array(pending.dropFirst())
            guard name != ".." else {
                current = Array(current.dropLast())
                continue
            }
            let here = Self.path(current + [name])
            switch step(at: here) {
            case .missing:
                let rest = [name] + pending
                return PathWalk(end: rest.contains("..") ? .unknown : .missing(parent: current, rest: rest), passed: passed)
            case .blocked:
                return PathWalk(end: .unknown, passed: passed)
            case .found:
                current += [name]
            case .link(let target):
                guard passed.count <= maximumHops else { return PathWalk(end: .unknown, passed: passed) }
                if target.hasPrefix("/") { current = [] }
                passed += [target.hasPrefix("/") ? target : Self.path(current + [target])]
                pending = names(in: target) + pending
            }
        }
        return PathWalk(end: .exists(Self.path(current)), passed: passed)
    }

    static func path(_ names: [String]) -> String { "/" + names.joined(separator: "/") }

    private enum Step { case found, missing, blocked, link(String) }

    private static func step(at path: String) -> Step {
        var info = stat()
        guard lstat(path, &info) == 0 else { return errno == ENOENT ? .missing : .blocked }
        if info.st_mode & S_IFMT == S_IFLNK {
            return (try? FileManager.default.destinationOfSymbolicLink(atPath: path)).map(Step.link) ?? .blocked
        }
        return info.st_flags & UInt32(SF_DATALESS) != 0 ? .blocked : .found
    }

    private static func names(in path: String) -> [String] {
        path.split(separator: "/").map(String.init).filter { $0 != "." }
    }
}
