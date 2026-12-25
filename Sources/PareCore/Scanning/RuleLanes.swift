import Foundation

/// Runs the custom scans of a rule list side by side in a few plain tasks, and hands each outcome back as it lands.
/// No task group: file-traversal rules start one of their own, and nesting groups has lost results before.
final class RuleLanes: Sendable {
    enum Outcome: Sendable {
        case finished(ScanRuleResult)
        case failed(message: String)
        /// No custom scan: the caller walks the rule's target folders itself.
        case needsTraversal
    }

    typealias Landed = (index: Int, outcome: Outcome)

    /// Half the cores, so blocking file calls never take every thread of the shared task pool.
    static let defaultCount = max(1, min(5, ProcessInfo.processInfo.activeProcessorCount / 2))

    /// Ends once every rule has landed, or after `cancel()`.
    let outcomes: AsyncStream<Landed>
    private let tasks: [Task<Void, Never>]

    init(rules: [any ScanRule], environment: ScanEnvironment, count: Int = RuleLanes.defaultCount) {
        let (stream, continuation) = AsyncStream.makeStream(of: Landed.self)
        let early = rules.indices.filter { rules[$0].startsEarly }
        let order = early + rules.indices.filter { !rules[$0].startsEarly }
        let queue = Queue(order: order, laneCount: max(1, count))
        outcomes = stream
        tasks = (0..<max(1, count)).map { _ in
            Task {
                while !Task.isCancelled, let index = queue.next() {
                    continuation.yield((index, await Self.scan(rules[index], environment: environment)))
                }
                if queue.laneEnded() { continuation.finish() }
            }
        }
    }

    func cancel() { tasks.forEach { $0.cancel() } }

    /// Returns when no rule is running any more.
    func waitUntilIdle() async {
        for task in tasks { await task.value }
    }

    private static func scan(_ rule: any ScanRule, environment: ScanEnvironment) async -> Outcome {
        do {
            return try await rule.customScanResult(environment: environment).map(Outcome.finished) ?? .needsTraversal
        } catch {
            return .failed(message: error.localizedDescription)
        }
    }

    /// Hands out rule indices in `order`, each to one lane.
    private final class Queue: @unchecked Sendable {
        private let lock = NSLock()
        private let order: [Int]
        private var position = 0
        private var lanesLeft: Int

        init(order: [Int], laneCount: Int) {
            self.order = order
            lanesLeft = laneCount
        }

        func next() -> Int? {
            lock.withLock {
                guard position < order.count else { return nil }
                defer { position += 1 }
                return order[position]
            }
        }

        /// True for the last lane to end.
        func laneEnded() -> Bool {
            lock.withLock {
                lanesLeft -= 1
                return lanesLeft == 0
            }
        }
    }
}
