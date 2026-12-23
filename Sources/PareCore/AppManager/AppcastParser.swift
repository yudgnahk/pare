import Foundation

/// One update a Sparkle feed offers.
struct AppcastItem: Equatable {
    /// Compared with `CFBundleVersion`.
    var build: String?
    /// Compared with `CFBundleShortVersionString`, and only when no build is given.
    var shortVersion: String?
    var channel: String?
    var minimumSystem: String?
    var maximumSystem: String?
    var operatingSystem: String?
    var downloadURL: URL?
    var pageURL: URL?

    var hasVersion: Bool { build != nil || shortVersion != nil }

    /// False for beta channels, other systems and macOS versions this Mac doesn't run.
    func isOffered(onSystem system: String) -> Bool {
        guard channel == nil, operatingSystem.map({ $0.lowercased() == "macos" }) ?? true else { return false }
        if let minimumSystem, AppVersionOrder.compare(system, minimumSystem) == .orderedAscending { return false }
        if let maximumSystem, AppVersionOrder.compare(system, maximumSystem) == .orderedDescending { return false }
        return true
    }
}

/// Reads versions from the enclosure's attributes and from elements; current feeds use the elements.
final class AppcastParser: NSObject, XMLParserDelegate {
    private var items: [AppcastItem] = []
    private var current: AppcastItem?
    private var text = ""
    /// Delta updates carry their own enclosures, which are not the full download.
    private var isInDeltas = false

    static func items(in data: Data) -> [AppcastItem] {
        let delegate = AppcastParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.items
    }

    /// The newest item this Mac may be offered; items with a build win over ones that only name a version.
    static func newest(in items: [AppcastItem], system: String) -> AppcastItem? {
        let offered = items.filter { $0.hasVersion && $0.isOffered(onSystem: system) }
        let withBuild = offered.filter { $0.build != nil }
        if !withBuild.isEmpty { return newest(withBuild) { $0.build ?? "" } }
        return newest(offered) { $0.shortVersion ?? "" }
    }

    private static func newest(_ items: [AppcastItem], version: (AppcastItem) -> String) -> AppcastItem? {
        items.dropFirst().reduce(items.first) { best, item in
            guard let best else { return item }
            return AppVersionOrder.isNewer(version(item), than: version(best)) ? item : best
        }
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String]
    ) {
        text = ""
        switch elementName {
        case "item": current = AppcastItem()
        case "sparkle:deltas": isInDeltas = true
        case "enclosure" where !isInDeltas: readEnclosure(attributes)
        default: break
        }
    }

    private func readEnclosure(_ attributes: [String: String]) {
        guard var item = current else { return }
        item.build = item.build ?? attributes["sparkle:version"]
        item.shortVersion = item.shortVersion ?? attributes["sparkle:shortVersionString"]
        item.operatingSystem = item.operatingSystem ?? attributes["sparkle:os"]
        item.downloadURL = attributes["url"].flatMap(Self.webURL) ?? item.downloadURL
        current = item
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) { text += String(decoding: CDATABlock, as: UTF8.self) }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        if elementName == "sparkle:deltas" { isInDeltas = false }
        if elementName == "item", let item = current {
            items.append(item)
            current = nil
        }
        guard !value.isEmpty, !isInDeltas else { return }
        switch elementName {
        case "sparkle:version": current?.build = value
        case "sparkle:shortVersionString": current?.shortVersion = value
        case "sparkle:channel": current?.channel = value
        case "sparkle:minimumSystemVersion": current?.minimumSystem = value
        case "sparkle:maximumSystemVersion": current?.maximumSystem = value
        case "link": current?.pageURL = Self.webURL(value)
        default: break
        }
    }

    /// The feed is not Pare's, and the address is handed to macOS to open.
    private static func webURL(_ string: String) -> URL? {
        guard let url = URL(string: string), ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        return url
    }
}
