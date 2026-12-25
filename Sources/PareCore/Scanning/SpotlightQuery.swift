import Foundation

struct SpotlightSearchResult: Sendable {
    let urls: [URL]
    /// True when the timeout fired before Spotlight finished gathering, so `urls` may be short.
    let timedOut: Bool
}

/// Bridges one `NSMetadataQuery`, which needs the main run loop, to async.
// Callbacks hold `self` strongly: a query freed before it finishes never resumes its continuation and hangs the scan.
// `lock` guards all state, so the observer and the timeout complete only once between them.
final class SpotlightQuery: NSObject, @unchecked Sendable {
    private let query = NSMetadataQuery()
    private let lock = NSLock()
    private var completion: ((SpotlightSearchResult) -> Void)?
    private var observer: NSObjectProtocol?
    private var finished = false
    /// Keeps `self` alive from `start` until `finish` even if local refs drop.
    private var retainUntilFinished: SpotlightQuery?

    /// Always answers, after `timeoutSeconds` at the latest; the caller decides what a cut-short list is worth.
    static func run(
        matching predicate: @escaping @Sendable () -> NSPredicate, scope: String, timeoutSeconds: TimeInterval
    ) async -> SpotlightSearchResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                SpotlightQuery().start(matching: predicate(), scope: scope, timeoutSeconds: timeoutSeconds) { result in
                    continuation.resume(returning: result)
                }
            }
        }
    }

    /// Main queue only, once per query.
    func start(
        matching predicate: NSPredicate, scope: String, timeoutSeconds: TimeInterval,
        completion: @escaping (SpotlightSearchResult) -> Void
    ) {
        lock.withLock {
            self.completion = completion
            self.retainUntilFinished = self
        }
        query.predicate = predicate
        query.searchScopes = [scope]

        let observer = NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main
        ) { [self] _ in
            self.finish(timedOut: false)
        }
        lock.withLock { self.observer = observer }

        query.start()

        DispatchQueue.main.asyncAfter(deadline: .now() + timeoutSeconds) { [self] in
            self.finish(timedOut: true)
        }
    }

    /// Main queue only. The first caller through the locked flag wins; later ones do nothing.
    func finish(timedOut: Bool) {
        let alreadyFinished: Bool = lock.withLock {
            if finished { return true }
            finished = true
            return false
        }
        guard !alreadyFinished else { return }

        query.stop()
        let observer = lock.withLock { () -> NSObjectProtocol? in
            defer { self.observer = nil }
            return self.observer
        }
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }

        let urls = (0..<query.resultCount).compactMap { index -> URL? in
            let item = query.result(at: index) as? NSMetadataItem
            return (item?.value(forAttribute: NSMetadataItemPathKey) as? String).map { URL(fileURLWithPath: $0) }
        }
        let completion = lock.withLock { () -> ((SpotlightSearchResult) -> Void)? in
            defer { self.completion = nil }
            return self.completion
        }
        completion?(SpotlightSearchResult(urls: urls, timedOut: timedOut))
        lock.withLock { retainUntilFinished = nil }
    }
}
