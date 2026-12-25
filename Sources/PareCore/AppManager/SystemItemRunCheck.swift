import Foundation

/// Asks launchd which system files have a job running now; read-only, and no answer claims nothing.
public struct SystemItemRunCheck: Sendable {
    /// Returns `launchctl print <target>` output, or nil when it failed or timed out.
    public typealias Print = @Sendable (String) async -> String?

    public static let maxCalls = 8
    public static let timeoutSeconds: TimeInterval = 2

    private let uid: uid_t
    private let print: Print

    public init(uid: uid_t = getuid(), print: Print? = nil) {
        self.uid = uid
        self.print = print ?? { target in
            await ToolCommandRunner(timeoutSeconds: Self.timeoutSeconds).capture(
                executable: URL(fileURLWithPath: LaunchctlAgentUnloader.launchctlPath), arguments: ["print", target]
            )
        }
    }

    /// Paths of the items whose job runs now. Owned files are asked first; past the cap nothing is claimed.
    public func running(among items: [SystemItem]) async -> Set<String> {
        let ordered = items.filter { $0.ownership == .owned } + items.filter { $0.ownership != .owned }
        var asked: Set<String> = []
        var outputs: [String: String] = [:]
        var running: Set<String> = []
        for item in ordered {
            guard let target = target(of: item), !Task.isCancelled else { continue }
            if !asked.contains(target) {
                guard asked.count < Self.maxCalls else { continue }
                asked.insert(target)
                outputs[target] = await print(target)
            }
            if let output = outputs[target], Self.isRunning(item, output: output) { running.insert(item.path) }
        }
        return running
    }

    /// System LaunchAgents load into the user's session, daemons and helpers into the system domain.
    func target(of item: SystemItem) -> String? {
        guard let label = item.label, SystemItemAdvisor.isUsableLabel(label) else { return nil }
        return item.category == .launchAgents ? "gui/\(uid)/\(label)" : "system/\(label)"
    }

    /// Loaded is not running: the job must name this file and have a running state or a process.
    static func isRunning(_ item: SystemItem, output: String) -> Bool {
        let fields = topLevelFields(of: output)
        let namesThisFile = item.category == .privilegedHelpers ? fields["program"] == item.path : fields["path"] == item.path
        let hasProcess = fields["pid"].flatMap { Int($0) }.map { $0 > 0 } ?? false
        return namesThisFile && (fields["state"] == "running" || hasProcess)
    }

    /// The service's own fields, one tab deep; nested blocks are ignored.
    static func topLevelFields(of output: String) -> [String: String] {
        var fields: [String: String] = [:]
        for line in output.split(separator: "\n") where line.hasPrefix("\t") && !line.hasPrefix("\t\t") {
            guard let separator = line.range(of: " = ") else { continue }
            let key = String(line[line.index(after: line.startIndex)..<separator.lowerBound])
            let value = line[separator.upperBound...]
            guard !value.hasSuffix("{"), fields[key] == nil else { continue }
            fields[key] = String(value)
        }
        return fields
    }
}
