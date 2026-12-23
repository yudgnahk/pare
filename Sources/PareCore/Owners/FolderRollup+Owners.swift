import Foundation

extension FolderRollup {
    /// Renames category rows and tool groups to their owner's name, so both browse modes agree.
    public static func relabelingTools(
        _ aggregate: FolderAggregate,
        ownerByFolderId: [String: FolderOwner]
    ) -> FolderAggregate {
        var result = aggregate
        let keys = ownerByFolderId.mapValues(\.key)
        var details: [String: String] = [:]
        for owner in ownerByFolderId.values {
            details[owner.key] = owner.projectRoot.map(abbreviatePath)
        }
        for (category, rows) in aggregate.rowsByCategory {
            let relabeled = rows.map { row in
                ownerByFolderId[row.id].map { row.withToolName($0.displayName) } ?? row
            }
            result.rowsByCategory[category] = relabeled
            result.toolGroupsByCategory[category] = makeToolGroups(
                category: category, rows: relabeled, ownerKeyByFolderId: keys, detailByOwnerKey: details
            )
        }
        return result
    }
}

extension CategoryFolderRow {
    func withToolName(_ name: String) -> CategoryFolderRow {
        CategoryFolderRow(
            id: id, folderPath: folderPath, displayPath: displayPath, totalBytes: totalBytes,
            itemCount: itemCount, riskLevel: riskLevel, isSelectable: isSelectable,
            toolName: name, hasPartialSize: hasPartialSize
        )
    }
}
