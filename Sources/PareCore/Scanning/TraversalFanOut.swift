import Foundation

extension TraversalResult {
    /// Runs `collect` once per folder side by side and joins the results; none start after cancellation.
    /// `collect` must not open a task group: groups nested over actors once made scans return nothing.
    static func merging(
        _ directories: [URL],
        collect: @escaping @Sendable (URL) async -> TraversalResult
    ) async -> TraversalResult {
        await withTaskGroup(of: TraversalResult.self) { group in
            for directory in directories {
                guard !Task.isCancelled else { break }
                group.addTask {
                    await collect(directory)
                }
            }

            var allFiles: [ScannedFile] = []
            var unreadable: Set<String> = []
            for await result in group {
                allFiles.append(contentsOf: result.files)
                unreadable.formUnion(result.unreadablePaths)
            }
            return TraversalResult(files: allFiles, unreadablePaths: unreadable)
        }
    }
}
