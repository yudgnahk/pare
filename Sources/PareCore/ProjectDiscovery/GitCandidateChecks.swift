import Darwin
import Foundation

/// Filesystem facts that git's answers about a candidate folder cannot be trusted without.
enum GitCandidateChecks {
    /// A `.git` inside the candidate makes it a repository of its own; any error but "no such entry" counts as present.
    static func holdsOwnGitEntry(_ directory: String) -> Bool {
        var info = stat()
        return lstat(directory + "/.git", &info) == 0 || errno != ENOENT
    }

    /// What git asks of a git directory before using it. It skips anything less and answers from a folder further up.
    static func isUsableGitDirectory(_ directory: URL) -> Bool {
        guard let head = firstLine(of: directory.appending(path: "HEAD")), isHead(head) else { return false }
        // A linked worktree keeps its objects and refs in the main repository.
        if FileManager.default.fileExists(atPath: directory.appending(path: "commondir").path) { return true }
        return ["objects", "refs"].allSatisfy { name in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: directory.appending(path: name).path, isDirectory: &isDirectory)
                && isDirectory.boolValue
        }
    }

    /// True for the `.git` file of a `git worktree add`, and for one that cannot be read. A submodule's names `/modules/`.
    static func isLinkedWorktreeFile(_ dotGit: URL) -> Bool {
        var info = stat()
        guard lstat(dotGit.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return false }
        guard let line = firstLine(of: dotGit) else { return true }
        return line.hasPrefix("gitdir:") && line.split(separator: "/").contains("worktrees")
    }

    private static func isHead(_ line: String) -> Bool {
        if line.hasPrefix("ref:") {
            return line.dropFirst("ref:".count).drop(while: \.isWhitespace).hasPrefix("refs/")
        }
        return line.count >= objectNameLength && line.allSatisfy(\.isHexDigit)
    }

    private static let objectNameLength = 40
    /// Longer than any path macOS accepts; a file that only borrows the name can be any size.
    private static let maxGitFileBytes = 4096

    /// Nil when `url` is not a readable regular file; empty for an empty one.
    private static func firstLine(of url: URL) -> String? {
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxGitFileBytes) ?? Data() else { return nil }
        return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    }

    /// False when git's toplevel plus prefix (a `core.worktree` can point anywhere) is not this very folder.
    static func isInside(top: String, relative: String, directory: String) -> Bool {
        guard let expected = realPath(top + "/" + relative), let actual = realPath(directory) else { return false }
        return expected == actual
    }

    private static func realPath(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }
}
