#if DEBUG
import PareCore
import SwiftUI

extension SnapshotRenderer {
    private static let longFolder = "/Users/you/Projects/tidepool-workspace/services/harbord-ingest/"
        + "generated/build-output/debug/intermediate-caches/lumen-notes-preview-renderer"
    private static let folders = ["/Users/you/Projects/tidepool-site", "/Users/you/Movies", longFolder]

    /// Excluded Paths and Project Scan Paths through the real route; `09d` to `09j`.
    static var pathPageScenes: [Scene] {
        let width = AppTheme.Window.minWidth, height = AppTheme.Window.minHeight
        return [
            Scene(name: "09d-excluded-paths-settings", destination: .settings) { open(.exclusions, in: .settings, $0) },
            Scene(name: "09e-excluded-paths-empty-smart-scan", destination: .smartScan) { store in
                store.tasks.open(.exclusions, in: .smartScan)
            },
            Scene(name: "09f-excluded-paths-unreadable", destination: .smartScan, width: width, height: height) { store in
                unreadableExclusions(store)
            },
            Scene(name: "09g-excluded-paths-largest-text", destination: .smartScan,
                  width: width, height: height, sheet: zoomedShell(.smartScan)) { open(.exclusions, in: .smartScan, $0) },
            Scene(name: "09h-project-paths-settings", destination: .settings) { open(.projectPaths, in: .settings, $0) },
            Scene(name: "09i-project-paths-empty-smallest", destination: .smartScan, width: width, height: height) { store in
                store.tasks.open(.projectPaths, in: .smartScan)
            },
            Scene(name: "09j-project-paths-largest-text", destination: .settings,
                  width: width, height: height, sheet: zoomedShell(.settings)) { open(.projectPaths, in: .settings, $0) },
        ]
    }

    private static func open(_ page: SubPage, in destination: AppDestination, _ store: AppModelStore) {
        folders.forEach { store.exclusions.add(folder: URL(fileURLWithPath: $0)) }
        folders.forEach(store.projectPathStore.add)
        store.tasks.open(page, in: destination)
    }

    /// The list loads once, then the file on disk turns to garbage: the rows stay under the error.
    private static func unreadableExclusions(_ store: AppModelStore) {
        let file = SnapshotFixtures.temporaryExclusionsFile()
        store.exclusions = ExclusionListViewModel(store: ExclusionStore(fileURL: file))
        open(.exclusions, in: .smartScan, store)
        do {
            try Data("not json".utf8).write(to: file)
        } catch {
            NSLog("Snapshot fixture not written: \(error.localizedDescription)")
        }
    }

    private static func zoomedShell(_ destination: AppDestination) -> @MainActor (AppModelStore) -> AnyView {
        { store in
            // Set inside the reader, so it wins over the stored zoom without writing to UserDefaults.
            let scale = DisplayScale(sizeClass: .compact, baseFactor: DisplayScale.compactBase, userZoom: TextZoomController.maxFactor)
            return AnyView(MainShellView(selection: .constant(destination), models: store).environment(\.pareDisplayScale, scale))
        }
    }
}
#endif
