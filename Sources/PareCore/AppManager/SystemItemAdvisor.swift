import Foundation

/// Whose a file in `/Library` is, as far as Pare can prove.
public enum SystemItemOwnership: Sendable, Equatable {
    case owned
    /// Another installed app uses it.
    case shared(with: String)
    case unsure
}

/// One launch file or privileged helper that Pare shows and never moves.
public struct SystemItem: Identifiable, Sendable, Equatable {
    public let path: String
    public let category: AppLeftoverCategory
    public let ownership: SystemItemOwnership
    /// The launchd label; nil when it could not be read.
    public let label: String?

    public var id: String { path }

    public init(path: String, category: AppLeftoverCategory, ownership: SystemItemOwnership, label: String?) {
        self.path = path
        self.category = category
        self.ownership = ownership
        self.label = label
    }
}

/// Sorts an app's system files into owned, shared and unsure; read-only, and any doubt is unsure.
public struct SystemItemAdvisor: Sendable {
    private let reader: SystemItemReader

    public init(reader: SystemItemReader = .live) {
        self.reader = reader
    }

    private struct Context {
        let app: InstalledApp
        let appID: String
        let others: [InstalledApp]
        /// Another installed copy with the same bundle ID uses everything this one does.
        let otherCopy: InstalledApp?
        let ownHelpers: Set<String>
        let otherHelpers: [DeclaredHelpers]
    }

    private struct DeclaredHelpers {
        let app: InstalledApp
        let names: Set<String>
    }

    /// `installed` may include `app` itself; it is left out by path.
    public func advise(leftovers: [AppLeftover], of app: InstalledApp, installed: [InstalledApp]) -> [SystemItem] {
        let files = leftovers.filter { $0.reportOnlyReason == AppUninstaller.systemLaunchItemReason }
        guard !files.isEmpty else { return [] }
        let appID = (app.bundleID ?? "").lowercased()
        let others = installed.filter { $0.path != app.path }
        let context = Context(
            app: app, appID: appID, others: others,
            otherCopy: appID.isEmpty ? nil : others.first { $0.bundleID?.lowercased() == appID },
            ownHelpers: declaredHelpers(of: app),
            otherHelpers: others.map { DeclaredHelpers(app: $0, names: declaredHelpers(of: $0)) }.filter { !$0.names.isEmpty }
        )
        return files.map { item(for: $0, context) }
    }

    private func item(for leftover: AppLeftover, _ context: Context) -> SystemItem {
        func made(_ ownership: SystemItemOwnership, label: String? = nil) -> SystemItem {
            SystemItem(path: leftover.path, category: leftover.category, ownership: ownership, label: label)
        }
        guard !context.appID.isEmpty, reader.kind(leftover.path) == .file else { return made(.unsure) }
        let name = (leftover.path as NSString).lastPathComponent
        if leftover.category == .privilegedHelpers {
            return made(helperOwnership(name: name, context), label: Self.isUsableLabel(name) ? name : nil)
        }
        guard let plist = reader.plist(at: leftover.path), let label = plist["Label"] as? String,
              Self.isUsableLabel(label) else { return made(.unsure) }
        return made(launchFileOwnership(plist: plist, label: label, fileName: name, context), label: label)
    }

    private func helperOwnership(name: String, _ context: Context) -> SystemItemOwnership {
        if let copy = context.otherCopy { return .shared(with: copy.name) }
        if let other = context.otherHelpers.first(where: { $0.names.contains(name) }) { return .shared(with: other.app.name) }
        return context.ownHelpers.contains(name) ? .owned : .unsure
    }

    private func launchFileOwnership(
        plist: [String: Any], label: String, fileName: String, _ context: Context
    ) -> SystemItemOwnership {
        let associated = Associated(plist["AssociatedBundleIdentifiers"])
        let program = (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first
        if let other = sharer(associated: associated, program: program, label: label, context) {
            return .shared(with: other.name)
        }
        guard let program, isPlainProgram(program, context) else { return .unsure }
        switch associated {
        case .malformed: return .unsure
        case .ids(let ids) where ids.contains(where: { $0 != context.appID }): return .unsure
        case .ids(let ids) where !ids.isEmpty: return .owned
        case .ids, .absent: break
        }
        let isExactName = ScanPolicy.bundleIDNameMatch(fileName, bundleID: context.appID) == .exact
        let isInBundle = Self.isInside(program, context.app.path)
        // SMJobBless installs a declared helper's plist under exactly this name.
        let isDeclared = context.ownHelpers.contains(label) && fileName == label + ".plist"
        return isExactName || isInBundle || isDeclared ? .owned : .unsure
    }

    /// Checked before any proof of ownership: another app that uses the file always wins.
    private func sharer(associated: Associated, program: String?, label: String, _ context: Context) -> InstalledApp? {
        if let copy = context.otherCopy { return copy }
        if case .ids(let ids) = associated,
           let other = context.others.first(where: { app in app.bundleID.map { ids.contains($0.lowercased()) } ?? false }) {
            return other
        }
        if let program, let other = context.others.first(where: { Self.isInside(program, $0.path) }) { return other }
        let programName = program.map { ($0 as NSString).lastPathComponent }
        return context.otherHelpers.first { $0.names.contains(label) || programName.map($0.names.contains) == true }?.app
    }

    /// The program must be there and be a real file; inside the app, no folder on the way may be a link.
    private func isPlainProgram(_ program: String, _ context: Context) -> Bool {
        let parts = (program as NSString).pathComponents
        guard program.hasPrefix("/"), !parts.contains(".."), !parts.contains("."), reader.kind(program) == .file else { return false }
        return !Self.isInside(program, context.app.path) || reader.isLinkFree(program, below: context.app.path)
    }

    private func declaredHelpers(of app: InstalledApp) -> Set<String> {
        let declared = reader.infoPlist(ofBundleAt: app.path)?["SMPrivilegedExecutables"] as? [String: Any]
        return Set((declared ?? [:]).keys)
    }

    static func isInside(_ path: String, _ bundlePath: String) -> Bool {
        path.count > bundlePath.count && ScanPolicy.isEqualToOrDescendant(path: path.lowercased(), rootPath: bundlePath.lowercased())
    }

    /// A label is passed to launchctl as part of a service target, so it must be one plain word.
    static func isUsableLabel(_ label: String) -> Bool {
        !label.isEmpty && !label.contains("/") && !label.contains(where: \.isWhitespace)
    }
}

/// `AssociatedBundleIdentifiers` is a string or a list of strings; anything else proves nothing.
private enum Associated {
    case absent
    case ids([String])
    case malformed

    init(_ value: Any?) {
        switch value {
        case nil: self = .absent
        case let one as String: self = .ids([one.lowercased()])
        case let many as [String]: self = .ids(many.map { $0.lowercased() })
        default: self = .malformed
        }
    }
}
