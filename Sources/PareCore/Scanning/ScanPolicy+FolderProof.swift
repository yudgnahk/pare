import Foundation

// MARK: - What a cleanup gate has proven about one folder

extension ScanPolicy {

    /// Set by `CleanupEngine` right after the named gate passed for that very folder, never from a name or a label.
    public enum FolderProof: Sendable, Equatable, CaseIterable {
        /// `oldAppCopyRefusal` returned nil.
        case oldAppCopy
        /// `isReclaimableProjectDependency` and its git evidence held.
        case projectDependency
        /// `isReclaimableProjectArtifact` and `provesProjectArtifact` held.
        case projectArtifact
        /// `isReclaimableOldPnpmStore` held.
        case oldPnpmStore
    }

    /// No single tool owns these: scripts keep sign-ins there too, so they always get the full name check.
    static let sharedCacheArtifactNames: Set<String> = [".cache"]

    /// Stricter than the gate that admits an artifact: the project's own git ignores it and tracks nothing inside, or,
    /// outside git, the manifest that regenerates that kind of folder sits beside it.
    public static func provesProjectArtifact(
        _ url: URL,
        status: GitArtifactStatus?,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        let project = url.deletingLastPathComponent()
        guard isProjectArtifact(url), !sharedCacheArtifactNames.contains(url.lastPathComponent.lowercased()),
              !isHomeOrAncestor(project, home: home), !isInsideLibraryOrAppBundle(url) else {
            return false
        }
        switch status {
        case .ignoredUntracked:
            // A dotfiles repo at home often ignores everything, which says nothing about this folder.
            return gitDirectory(enclosing: project, homeDirectory: home).map(GitCandidateChecks.isUsableGitDirectory) ?? false
        case .notInRepository:
            return projectArtifactRequiredSiblingMarkers[url.lastPathComponent.lowercased()] != nil
                && hasRequiredSiblingMarker(url)
        case .notIgnored, .containsTrackedFiles, .gitUnavailable, .gitTooOld, .refused, .failed, nil:
            return false
        }
    }
}

extension GitArtifactInspecting {
    /// Git evidence for one cleanup batch. Artifacts that pass without it are asked about in a second call, so a slow
    /// answer there never costs a folder that needs one.
    func cleanupEvidence(for findings: [ScanFinding]) async -> [String: GitArtifactStatus] {
        let required = findings.map { URL(fileURLWithPath: $0.path) }.filter {
            ScanPolicy.requiresGitIgnoreEvidence($0) || ScanPolicy.isProjectDependencyDirectory($0.lastPathComponent)
        }
        let optional = findings.filter { $0.category == .projectArtifacts }.map { URL(fileURLWithPath: $0.path) }.filter {
            ScanPolicy.isProjectArtifact($0) && !ScanPolicy.requiresGitIgnoreEvidence($0)
        }
        let evidence = await statuses(for: required)
        guard !optional.isEmpty else { return evidence }
        return evidence.merging(await statuses(for: optional)) { first, _ in first }
    }
}
