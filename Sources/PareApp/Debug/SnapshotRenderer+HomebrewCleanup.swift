#if DEBUG
import PareCore
import SwiftUI

/// `brew cleanup` on the task screen: the preview, the armed question, nothing to clean and a finished run; `10za` to `10ze`.
extension SnapshotRenderer {
    static var homebrewCleanupScenes: [Scene] {
        let ready = BrewCleanupTask().showing(.ready(cleanupPreview))
        return [
            cleanup("10za-homebrew-cleanup-preview") { $0.applySnapshotCleanup(ready) },
            cleanup("10zb-homebrew-cleanup-confirm") { $0.applySnapshotCleanup(ready.armed(true)) },
            cleanup("10ze-homebrew-cleanup-list-changed") {
                $0.applySnapshotCleanup(ready.started().backToReview(with: cleanupPreview))
            },
            cleanup("10zc-homebrew-cleanup-nothing") { $0.applySnapshotCleanup(BrewCleanupTask().showing(.nothingToClean)) },
            cleanup("10zd-homebrew-cleanup-done") { model in
                model.applySnapshotCleanup(
                    ready.started().ended(.finished(freedBytes: cleanupPreview.totalBytes)), log: cleanupLog
                )
            },
        ]
    }

    /// What `brew cleanup -n` prints, so the scenes go through the real parser.
    private static let cleanupPreview = BrewCleanupPreview.parse("""
        Would remove: /opt/homebrew/Cellar/imagemagick/7.1.1-47 (812 files, 31.4MB)
        Would remove: /opt/homebrew/Cellar/pandoc/3.7.0.2 (11 files, 208.5MB)
        Would remove: /opt/homebrew/Cellar/cmake/4.0.3 (3,811 files, 71.9MB)
        Would remove: /Users/sam/Library/Caches/Homebrew/downloads/8c1f0e5d2a--tidepool-2.4.0.dmg (184.2MB)
        Would remove: /Users/sam/Library/Caches/Homebrew/pandoc--3.7.0.2.arm64_sequoia.bottle.tar.gz (36.1MB)
        Would remove: /Users/sam/Library/Logs/Homebrew/cmake (4 files, 512.3KB)
        ==> This operation would free approximately 532.6MB of disk space.
        """)

    private static let cleanupLog = [
        "Removing: /opt/homebrew/Cellar/imagemagick/7.1.1-47... (812 files, 31.4MB)",
        "Removing: /opt/homebrew/Cellar/pandoc/3.7.0.2... (11 files, 208.5MB)",
        "Removing: /opt/homebrew/Cellar/cmake/4.0.3... (3,811 files, 71.9MB)",
        "Removing: /Users/sam/Library/Caches/Homebrew/downloads/8c1f0e5d2a--tidepool-2.4.0.dmg... (184.2MB)",
        "Removing: /Users/sam/Library/Caches/Homebrew/pandoc--3.7.0.2.arm64_sequoia.bottle.tar.gz... (36.1MB)",
        "Removing: /Users/sam/Library/Logs/Homebrew/cmake... (4 files, 512.3KB)",
        "==> This operation has freed approximately 532.6MB of disk space.",
    ]

    private static func cleanup(_ name: String, prepare: @escaping @MainActor (HomebrewManagerViewModel) -> Void) -> Scene {
        Scene(name: name, destination: .homebrew, width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight) { store in
            prepare(store.homebrew)
        }
    }
}
#endif
