import Foundation

public struct ScanRunner: Sendable {
    private let environment: ScanEnvironment
    private let traversal: any FileTraversing
    private let exclusionList: ExclusionList
    /// An excluded path cannot be recognised then, so no finding may stay `.safe` and pre-ticked.
    private let isExclusionListUnreadable: Bool
    private let cache: ScanMetadataCache?
    /// Nil by default so tests never read the real cleanup history; the app and CLI pass one in.
    private let regrowth: RegrowthDetector?

    /// `exclusionList` is nil when the user's list exists but could not be read.
    public init(
        environment: ScanEnvironment = .current(),
        traversal: any FileTraversing = FileSystemTraversal(),
        exclusionList: ExclusionList? = .empty,
        cache: ScanMetadataCache? = nil,
        regrowth: RegrowthDetector? = nil
    ) {
        self.environment = environment
        self.traversal = traversal
        self.exclusionList = exclusionList ?? .empty
        self.isExclusionListUnreadable = exclusionList == nil
        self.cache = cache
        self.regrowth = regrowth
    }

    /// Progress callback: (completedRules, totalRules, lastRuleTitle).
    public typealias ProgressHandler = @Sendable (Int, Int, String) -> Void

    /// `forceRescan` is kept for callers; every run already starts from an empty listing cache.
    public func run(
        rules: [any ScanRule],
        forceRescan: Bool = false,
        onProgress: ProgressHandler? = nil
    ) async -> ScanReport {
        let effectiveTraversal: any FileTraversing
        if let cache {
            // Listings live for one run only: a root's mtime misses changes in nested folders.
            await cache.invalidate()
            effectiveTraversal = CachedFileTraversal(inner: traversal, cache: cache)
        } else {
            effectiveTraversal = traversal
        }

        // Fresh per-scan size index: rules sizing overlapping trees share one
        // walk per directory within this run, but never across runs.
        let runEnvironment = environment.withFreshSizeIndex()
        let outcomes = await outcomes(
            of: rules, environment: runEnvironment, traversal: effectiveTraversal, onProgress: onProgress
        )

        // Persist the mtime index once per scan (stores only mark it dirty).
        await cache?.flush()
        return report(from: outcomes)
    }

    /// Custom scans run side by side; rules that need file listings run here one at a time. Results are in rule order.
    private func outcomes(
        of rules: [any ScanRule],
        environment: ScanEnvironment,
        traversal: any FileTraversing,
        onProgress: ProgressHandler?
    ) async -> [(ruleIndex: Int, outcome: RuleOutcome)] {
        for rule in rules where !Task.isCancelled { await rule.prepare(environment: environment) }
        let lanes = RuleLanes(rules: rules, environment: environment)
        var landed: [Int: RuleOutcome] = [:]
        await withTaskCancellationHandler {
            for await (index, scanned) in lanes.outcomes {
                guard !Task.isCancelled else { break }
                landed[index] = await outcome(of: rules[index], scanned: scanned, environment: environment, traversal: traversal)
                onProgress?(landed.count, rules.count, rules[index].title)
            }
            await lanes.waitUntilIdle()
        } onCancel: {
            lanes.cancel()
        }
        return landed.sorted { $0.key < $1.key }.map { (ruleIndex: $0.key, outcome: $0.value) }
    }

    private func report(from outcomes: [(ruleIndex: Int, outcome: RuleOutcome)]) -> ScanReport {
        let tagged = outcomes.flatMap { ruleIndex, outcome in
            outcome.findings.map { (ruleIndex: ruleIndex, finding: $0) }
        }
        // Rules overlap (same folder, or a folder and files inside it); totals must count each path once.
        let findings = FindingDeduplicator.deduplicate(tagged)
        var grouped: [ScanCategory: (Int64, Int)] = [:]
        for finding in findings {
            accumulateReclaimable(finding, into: &grouped)
        }
        let summaries = grouped
            .map { category, value in
                ScanCategorySummary(
                    category: category,
                    reclaimableBytes: value.0,
                    fileCount: value.1
                )
            }
            .sorted { $0.reclaimableBytes > $1.reclaimableBytes }

        // Post-pass on the deduped findings: only risk, reason and annotations change, so the summaries above stay valid.
        let regrown = regrowth?.apply(to: findings) ?? findings
        let finalFindings = isExclusionListUnreadable ? regrown.map(Self.heldForUnreadableExclusions) : regrown

        return ScanReport(
            findings: finalFindings,
            summaries: summaries,
            ruleFailures: outcomes.compactMap(\.outcome.failure),
            unreadableLocations: Set(outcomes.flatMap(\.outcome.unreadablePaths)).sorted(),
            incompleteRules: outcomes.compactMap(\.outcome.incomplete)
        )
    }

    private static func heldForUnreadableExclusions(_ finding: ScanFinding) -> ScanFinding {
        guard finding.riskLevel == .safe else { return finding }
        return finding.copy(riskLevel: .review, reason: finding.reason + " — your exclusion list couldn't be read")
    }

    private struct RuleOutcome {
        var findings: [ScanFinding] = []
        var unreadablePaths: Set<String> = []
        var failure: ScanRuleFailure? = nil
        var incomplete: ScanIncompleteRule? = nil
    }

    private func outcome(
        of rule: any ScanRule,
        scanned: RuleLanes.Outcome,
        environment: ScanEnvironment,
        traversal: any FileTraversing
    ) async -> RuleOutcome {
        switch scanned {
        case .finished(let result):
            return RuleOutcome(
                findings: result.findings.filter { !isHeldByExclusion($0) },
                unreadablePaths: result.unreadablePaths,
                incomplete: result.incompleteMessage.map {
                    ScanIncompleteRule(ruleID: rule.id, ruleTitle: rule.title, message: $0)
                }
            )
        case .failed(let message):
            // A throwing rule is reported as failed, never as "found nothing".
            return RuleOutcome(failure: ScanRuleFailure(ruleID: rule.id, ruleTitle: rule.title, message: message))
        case .needsTraversal:
            return await traverse(rule, environment: environment, traversal: traversal)
        }
    }

    private func traverse(
        _ rule: any ScanRule,
        environment: ScanEnvironment,
        traversal: any FileTraversing
    ) async -> RuleOutcome {
        var outcome = RuleOutcome()
        let directories = rule.targetDirectories(environment: environment)
        let result = await traversal.collectFilesReportingErrors(in: directories)
        outcome.unreadablePaths = result.unreadablePaths

        for file in result.files {
            guard !Task.isCancelled else { break }
            guard include(file: file, rule: rule) else { continue }
            guard !exclusionList.isExcluded(file.url.path) else { continue }

            let finding = ScanFinding(
                category: rule.category,
                riskLevel: rule.riskLevel,
                reason: rule.reason,
                path: file.url.path,
                sizeBytes: file.sizeBytes,
                lastUsed: file.lastModified,
                confidence: rule.confidence
            )
            outcome.findings.append(finding)
        }

        return outcome
    }

    /// Cleanup never takes a folder that holds an excluded path, so it is not offered; size-only rows are never cleaned.
    private func isHeldByExclusion(_ finding: ScanFinding) -> Bool {
        finding.riskLevel == .advanced
            ? exclusionList.isExcluded(finding.path) : exclusionList.blocksRemoval(of: finding.path)
    }

    /// Category summaries and `totalReclaimableBytes` only include cleanable findings.
    /// `.advanced` items stay in `findings` for visibility but must not inflate reclaimable totals.
    private func accumulateReclaimable(
        _ finding: ScanFinding,
        into grouped: inout [ScanCategory: (Int64, Int)]
    ) {
        guard finding.riskLevel != .advanced else { return }
        let current = grouped[finding.category] ?? (0, 0)
        grouped[finding.category] = (current.0 + finding.sizeBytes, current.1 + 1)
    }

    private func include(file: ScannedFile, rule: any ScanRule) -> Bool {
        var values = URLResourceValues()
        values.contentModificationDate = file.lastModified
        return rule.include(fileURL: file.url, resourceValues: values)
    }
}
