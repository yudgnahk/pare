import Foundation

/// Checks for available updates via Sparkle (third-party apps) and Mac App Store.
/// Both channels run in parallel.
public struct OutdatedChecker: Sendable {

    private static let masLookupBase = "https://itunes.apple.com/lookup"
    private static let networkTimeout: TimeInterval = 10
    /// Real feeds stay far below this; a larger answer is not a feed.
    public static let feedByteLimit = 5 * 1024 * 1024

    /// Injected session — tests pass a `URLSession` whose configuration registers
    /// a stub `URLProtocol` so update checks run without network access.
    private let session: URLSession
    private let systemVersion: String
    private let feedByteLimit: Int

    public init(
        session: URLSession = .shared, systemVersion: String = OutdatedChecker.currentSystemVersion,
        feedByteLimit: Int = OutdatedChecker.feedByteLimit
    ) {
        self.session = session
        self.systemVersion = systemVersion
        self.feedByteLimit = feedByteLimit
    }

    public static var currentSystemVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    /// Asks each app's own feed, or the App Store for apps bought there.
    public func checkAll(_ apps: [InstalledApp]) async -> UpdateCheckReport {
        let own = apps.filter { !$0.isSystemApp }
        let checkable = own.filter { $0.bundleID != nil }
        async let sparkleResults = checkSparkle(checkable.filter { !$0.isMAS })
        async let masResults = checkMAS(checkable.filter { $0.isMAS })
        let sparkle = await sparkleResults
        let found = await masResults.reduce(into: sparkle.updates) { $0[$1.key] = $1.value }
        return UpdateCheckReport(updates: found, checkedCount: found.count + sparkle.nothingOffered, appCount: own.count)
    }

    // MARK: - Sparkle

    private enum FeedAnswer: Sendable {
        case unreadable
        /// The feed works but has nothing for this Mac, for example only betas.
        case nothingOffered
        case update(UpdateInfo)
    }

    private func checkSparkle(_ apps: [InstalledApp]) async -> (updates: [String: UpdateInfo], nothingOffered: Int) {
        await withTaskGroup(of: (id: String, answer: FeedAnswer).self) { group in
            for app in apps {
                guard let feed = Self.feedURL(of: app) else { continue }
                group.addTask { (app.id, await self.ask(feed, about: app)) }
            }
            var updates: [String: UpdateInfo] = [:]
            var nothingOffered = 0
            for await result in group {
                switch result.answer {
                case .unreadable: break
                case .nothingOffered: nothingOffered += 1
                case .update(let info): updates[result.id] = info
                }
            }
            return (updates, nothingOffered)
        }
    }

    private static func feedURL(of app: InstalledApp) -> URL? {
        let plist = NSDictionary(contentsOf: URL(fileURLWithPath: app.path).appendingPathComponent("Contents/Info.plist"))
        return (plist?["SUFeedURL"] as? String).flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private func ask(_ feed: URL, about app: InstalledApp) async -> FeedAnswer {
        let request = URLRequest(url: feed, timeoutInterval: Self.networkTimeout)
        guard let download = await download(request) else { return .unreadable }
        let items = AppcastParser.items(in: download.data)
        guard items.contains(where: \.hasVersion) else { return .unreadable }
        guard let newest = AppcastParser.newest(in: items, system: systemVersion) else { return .nothingOffered }
        return .update(Self.info(for: app, newest: newest, feed: download.finalURL ?? feed))
    }

    /// Stops as soon as the feed passes the limit; `finalURL` is where redirects ended.
    private func download(_ request: URLRequest) async -> (data: Data, finalURL: URL?)? {
        guard let (bytes, response) = try? await session.bytes(for: request) else { return nil }
        guard response.expectedContentLength <= Int64(feedByteLimit),
              let data = try? await CappedFeedReader.read(bytes, limit: feedByteLimit) else {
            bytes.task.cancel()
            return nil
        }
        return (data, response.url)
    }

    /// A feed's build is compared with the app's build, a feed that only names a version with the app's version.
    private static func info(for app: InstalledApp, newest: AppcastItem, feed: URL) -> UpdateInfo {
        let available = newest.build ?? newest.shortVersion ?? ""
        let short = newest.shortVersion ?? available
        return UpdateInfo(
            bundleID: app.bundleID ?? "",
            installedVersion: newest.build == nil ? app.version : app.buildVersion,
            availableVersion: available,
            displayVersion: short == app.version && short != available ? "\(short) (\(available))" : short,
            channel: .sparkle,
            updateURL: newest.downloadURL ?? newest.pageURL,
            feedURL: feed,
            isFeedSecure: feed.scheme?.lowercased() == "https"
        )
    }

    // MARK: - Mac App Store

    private func checkMAS(_ apps: [InstalledApp]) async -> [String: UpdateInfo] {
        guard !apps.isEmpty else { return [:] }

        var results: [String: UpdateInfo] = [:]
        let batches = apps.chunked(into: 25)

        await withTaskGroup(of: [(String, UpdateInfo)].self) { group in
            for batch in batches {
                group.addTask {
                    await self.fetchMASBatch(batch)
                }
            }
            for await batch in group {
                for (id, info) in batch { results[id] = info }
            }
        }
        return results
    }

    private func fetchMASBatch(_ apps: [InstalledApp]) async -> [(String, UpdateInfo)] {
        let bundleIDs = Set(apps.compactMap(\.bundleID)).sorted()
        guard !bundleIDs.isEmpty else { return [] }

        let joined = bundleIDs.joined(separator: ",")
        guard let url = URL(string: "\(Self.masLookupBase)?bundleId=\(joined)&entity=macSoftware&country=us") else {
            return []
        }

        var request = URLRequest(url: url, timeoutInterval: Self.networkTimeout)
        request.httpMethod = "GET"

        guard let (data, _) = try? await session.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let resultItems = json["results"] as? [[String: Any]] else {
            return []
        }

        // Two copies of one app share a bundle ID but can have different versions.
        let copies = Dictionary(grouping: apps) { $0.bundleID ?? "" }
        return resultItems.filter(isForThisMac).flatMap { item -> [(String, UpdateInfo)] in
            guard let bundleID = item["bundleId"] as? String,
                  let availableVersion = item["version"] as? String else { return [] }
            let page = (item["trackId"] as? Int).flatMap { URL(string: "macappstore://apps.apple.com/app/id\($0)") }
            return (copies[bundleID] ?? []).map { app in
                (app.id, UpdateInfo(
                    bundleID: bundleID, installedVersion: app.version, availableVersion: availableVersion,
                    channel: .mas, updateURL: page
                ))
            }
        }
    }
}

extension OutdatedChecker {
    /// For an ID shared with an iPhone app the store may answer with that app, `kind: "software"`, whose versions differ.
    private func isForThisMac(_ item: [String: Any]) -> Bool {
        guard item["kind"] as? String == "mac-software", let minimum = item["minimumOsVersion"] as? String else { return false }
        return AppVersionOrder.compare(systemVersion, minimum) != .orderedAscending
    }
}

// MARK: - Array chunking helper

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map {
            Array(self[$0..<Swift.min($0 + size, count)])
        }
    }
}
