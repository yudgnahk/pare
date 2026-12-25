import Foundation

/// Why DerivedData is in use while no file in it is open: Xcode and its builds keep few files open between steps.
public enum XcodeActivity: Sendable, Equatable, CaseIterable {
    case appRunning
    case buildRunning
    /// The process list could not be read.
    case unknown

    static let bundleIdentifier = "com.apple.dt.xcode"
    static let appExecutableName = "xcode"
    /// `xcodebuild` and the build services that it and Xcode start.
    static let buildExecutableNames: Set<String> = ["xcodebuild", "xcbbuildservice", "swbbuildservice"]

    /// Nil when neither Xcode nor a build runs; `executables` is nil when the process list could not be read.
    public static func current(runningApps: [RunningApp], executables: [String]?) -> XcodeActivity? {
        if runningApps.contains(where: { $0.bundleIdentifier?.lowercased() == bundleIdentifier }) { return .appRunning }
        guard let executables else { return .unknown }
        let names = Set(executables.map { ($0 as NSString).lastPathComponent.lowercased() })
        if names.contains(appExecutableName) { return .appRunning }
        return names.isDisjoint(with: buildExecutableNames) ? nil : .buildRunning
    }

    /// The in-use holder text; it reads after "Skipped: in use by".
    public var openHolder: String {
        switch self {
        case .appRunning: return "Xcode; quit Xcode first"
        case .buildRunning: return "an Xcode build; let it finish first"
        case .unknown: return "Xcode, possibly (process list unavailable)"
        }
    }
}
