#if DEBUG
import PareCore
import SwiftUI

extension SnapshotRenderer {
    /// "Needs your attention" on the results screen and its detail screen; `14` selects them all.
    static var attentionScenes: [Scene] {
        [
            resultsScene("14a-attention-four-rows", SnapshotFixtures.attentionFindings),
            resultsScene("14b-attention-one-row", SnapshotFixtures.attentionOneProblem),
            resultsScene("14c-attention-yours-only", SnapshotFixtures.attentionYoursOnly),
            Scene(name: "14d-attention-narrow", destination: .smartScan, width: 560, height: 420, sheet: narrowBlocks) { _ in },
            detailScene("14e-attention-detail", height: 1100),
            detailScene("14f-attention-detail-smallest", height: AppTheme.Window.minHeight),
            Scene(
                name: "14g-attention-detail-empty", destination: .smartScan,
                width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight
            ) { store in
                // A newer scan found nothing while the page was open.
                load(SnapshotFixtures.attentionFindings, into: store)
                store.tasks.open(.attention, in: .smartScan)
                load([], into: store)
            },
        ]
    }

    private static func load(_ findings: [ScanFinding], into store: AppModelStore) {
        store.scan.isAppInstalled = { _ in true }
        store.scan.applySnapshotResults(
            SnapshotFixtures.scanReport(attention: findings), cacheActivity: SnapshotFixtures.cacheActivity,
            owners: SnapshotFixtures.ownerInputs
        )
    }

    private static func resultsScene(_ name: String, _ findings: [ScanFinding]) -> Scene {
        Scene(name: name, destination: .smartScan, width: AppTheme.Window.minWidth, height: AppTheme.Window.minHeight) {
            load(findings, into: $0)
        }
    }

    private static func detailScene(_ name: String, height: CGFloat) -> Scene {
        Scene(name: name, destination: .smartScan, width: AppTheme.Window.minWidth, height: height) { store in
            load(SnapshotFixtures.attentionFindings, into: store)
            store.tasks.open(.attention, in: .smartScan)
        }
    }

    /// The block and one group under 620 pt: the fact sits under the title.
    private static func narrowBlocks(_: AppModelStore) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: AppTheme.Spacing.xl) {
            DiagnosticsBlock(
                content: SnapshotFixtures.attention(SnapshotFixtures.attentionFindings), onAction: { _ in }, onShowAll: {}
            )
            DiagnosticsBlock(
                content: SnapshotFixtures.attention(SnapshotFixtures.attentionOneProblem), onAction: { _ in }, onShowAll: {}
            )
            Spacer(minLength: 0)
        }
        .padding(AppTheme.Spacing.xl)
        .background(AppTheme.base))
    }
}
#endif
