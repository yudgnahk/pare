import SwiftUI
import PareCore

/// Read-only rows for space a folder walk can't reach, so the level total adds up to the disk's used space.
struct DiskVolumeAccountingFooter: View {
    let accounting: VolumeAccounting.Result
    let formatBytes: (Int64) -> String

    @Environment(\.pareDisplayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Not measurable here")
                .font(scale.font(11, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
            HStack(spacing: 16) {
                ForEach(accounting.systemRows) { row in
                    item(row.name, bytes: row.bytes, help: row.note)
                }
                item("Unaccounted", bytes: accounting.unaccountedBytes, help: VolumeAccounting.unaccountedNote)
                Spacer(minLength: 0)
                Text("Used \(formatBytes(accounting.usedBytes))")
                    .font(scale.font(11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.textTertiary)
                    .help("Measured \(formatBytes(accounting.measuredBytes)) + the rows on the left")
            }
        }
        .padding(.horizontal, AppTheme.Spacing.lg)
        .padding(.vertical, AppTheme.Spacing.sm)
        .accessibilityElement(children: .combine)
    }

    private func item(_ name: String, bytes: Int64, help: String) -> some View {
        HStack(spacing: 4) {
            Text(name)
                .foregroundStyle(AppTheme.textSecondary)
            Text(formatBytes(bytes))
                .monospacedDigit()
                .foregroundStyle(AppTheme.textPrimary)
        }
        .font(scale.font(11, weight: .medium))
        .lineLimit(1)
        .help(help)
    }
}

#if DEBUG
struct DiskVolumeAccountingFooter_Previews: PreviewProvider {
    static var previews: some View {
        DiskVolumeAccountingFooter(
            accounting: VolumeAccounting.reconcile(
                container: APFSContainerUsage(capacityBytes: 245_000_000_000, freeBytes: 29_000_000_000, volumes: [
                    APFSVolumeUsage(name: "Preboot", deviceIdentifier: "disk3s2", roles: ["Preboot"], bytesInUse: 9_600_000_000),
                    APFSVolumeUsage(name: "Recovery", deviceIdentifier: "disk3s3", roles: ["Recovery"], bytesInUse: 1_500_000_000),
                    APFSVolumeUsage(name: "Data", deviceIdentifier: "disk3s5", roles: ["Data"], bytesInUse: 190_000_000_000),
                ]),
                measuredBytes: 180_000_000_000,
                root: .systemRoot
            ),
            formatBytes: { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        )
        .frame(width: 720)
    }
}
#endif
