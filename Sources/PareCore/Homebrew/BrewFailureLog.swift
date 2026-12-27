import Foundation

/// Why Homebrew did not finish a package.
public enum BrewFailureReason: Sendable, Equatable {
    case needsPassword, downloadFailed
}

/// Reads the reason of each failed package from brew's output; only a line that names the package counts, anything else stays unknown.
public enum BrewFailureLog {
    private static let errorPrefix = "Error: "
    private static let downloadFailed = "Download failed"
    private static let commandFailed = "Failure while executing;"
    private static let sudoPath = "/usr/bin/sudo"
    /// Each ends the output Homebrew prints under a failed command.
    private static let sectionPrefixes = [errorPrefix, "Warning: ", "==> "]

    public static func reasons(in lines: [String], for step: BrewStep) -> [BrewTarget: BrewFailureReason] {
        var reasons: [BrewTarget: BrewFailureReason] = [:]
        var named: Set<BrewTarget> = []
        // Set only under the error of a sudo command: the same complaint can belong to a step Homebrew went on after.
        var failedSudo: BrewTarget?
        for line in lines {
            if let (target, message) = namedFailure(in: line, among: step.targets) {
                named.insert(target)
                // The last error of a package is the one that ended it.
                reasons[target] = message.hasPrefix(downloadFailed) ? .downloadFailed : nil
                failedSudo = message.hasPrefix(commandFailed) && message.contains(sudoPath) ? target : nil
            } else if sectionPrefixes.contains(where: line.hasPrefix) {
                failedSudo = nil
            } else if let target = failedSudo, BrewPasswordFailure.isShown(in: line) {
                reasons[target] = .needsPassword
            }
        }
        // A command for one package names it, so a complaint without an error line is about that one.
        if named.isEmpty, step.targets.count == 1, lines.contains(where: BrewPasswordFailure.isShown) {
            return [step.targets[0]: .needsPassword]
        }
        return reasons.filter { $0.value != .downloadFailed || !hasOtherDownloadProblem($0.key, in: lines) }
    }

    /// `Error: <token>: <message>`, with the tap in front for casks from elsewhere; older versions leave "Error: " out.
    private static func namedFailure(in line: String, among targets: [BrewTarget]) -> (BrewTarget, String)? {
        let isError = line.hasPrefix(errorPrefix)
        let text = isError ? line.dropFirst(errorPrefix.count) : line[...]
        guard let colon = text.range(of: ": ") else { return nil }
        let token = text[..<colon.lowerBound].split(separator: "/").last.map(String.init)
        let message = String(text[colon.upperBound...])
        guard isError || message.hasPrefix(downloadFailed) || message.hasPrefix(commandFailed),
              let target = targets.first(where: { $0.token == token }) else { return nil }
        return (target, message)
    }

    /// A wrong checksum or a full disk also ends as "Download failed", and the connection is not to blame.
    private static func hasOtherDownloadProblem(_ target: BrewTarget, in lines: [String]) -> Bool {
        lines.contains { line in
            line.contains("Could not write download to")
                || line.contains("reports different checksum") && line.split(separator: " ").contains { $0 == target.token }
        }
    }
}
