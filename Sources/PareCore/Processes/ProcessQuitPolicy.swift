import Foundation

/// Why a process cannot be quit from Pare.
public enum ProcessQuitBlock: Sendable, Equatable {
    case systemProcess
    case unknownExecutable
    case notYours
    case pare
    case startedByPare
    case runsPare
    case runsPaseoAgents
    case paseo

    public var reason: String {
        switch self {
        case .systemProcess: return "Part of macOS."
        case .unknownExecutable: return "Pare can't tell what this is."
        case .notYours: return "Owned by another user."
        case .pare: return "This is Pare."
        case .startedByPare: return "Started by Pare."
        case .runsPare: return "Pare runs under it."
        case .runsPaseoAgents: return "Paseo agents run under it."
        case .paseo: return "Close it in Paseo."
        }
    }
}

public enum ProcessQuitEligibility: Sendable, Equatable {
    case allowed
    /// Paseo, its agents and their MCP servers close in Paseo; a signal looks like a crash to its daemon.
    case viaPaseo(agentID: UUID?)
    case blocked(ProcessQuitBlock)
}

/// What the policy needs to know beyond the process itself.
public struct ProcessQuitContext: Sendable {
    public static let pareBundleIdentifier = "com.yudgnahk.pare"

    public let pareProcessID: Int32
    /// Pid in `~/.paseo/paseo.pid` (Paseo's supervisor), if readable.
    public let paseoSupervisorPID: Int32?
    /// Bundle id of an `.app` folder; injected so tests need no real bundles.
    public let bundleIdentifier: @Sendable (String) -> String?

    public init(
        pareProcessID: Int32 = getpid(),
        paseoSupervisorPID: Int32? = ProcessQuitContext.readPaseoSupervisorPID(),
        bundleIdentifier: @escaping @Sendable (String) -> String? = { Bundle(path: $0)?.bundleIdentifier }
    ) {
        self.pareProcessID = pareProcessID
        self.paseoSupervisorPID = paseoSupervisorPID
        self.bundleIdentifier = bundleIdentifier
    }

    /// `{"pid":28819,…}` from `~/.paseo/paseo.pid`; read only, never written.
    public static func readPaseoSupervisorPID(
        file: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".paseo/paseo.pid")
    ) -> Int32? {
        struct PIDFile: Decodable { let pid: Int32 }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.intValue <= 4096,
              let data = try? Data(contentsOf: file),
              let pid = try? JSONDecoder().decode(PIDFile.self, from: data).pid, pid > 1
        else { return nil }
        return pid
    }
}

/// Decides which processes Pare may quit; everything not provably the user's own app or tool is refused.
public enum ProcessQuitPolicy {
    /// Rules that need only the process itself; the quitter re-runs them on live data before signalling.
    public static func block(pid: Int32, executablePath: String?, context: ProcessQuitContext) -> ProcessQuitBlock? {
        if pid <= 1 { return .systemProcess }
        if pid == context.pareProcessID { return .pare }
        guard let executablePath, executablePath.hasPrefix("/") else { return .unknownExecutable }
        if ScanPolicy.isSystemExecutablePath(executablePath) { return .systemProcess }
        if let app = outermostAppPath(executablePath), context.bundleIdentifier(app) == ProcessQuitContext.pareBundleIdentifier {
            return .pare
        }
        return nil
    }

    /// True for Paseo's own processes: its app bundle or its supervisor pid.
    public static func isPaseo(pid: Int32, executablePath: String?, context: ProcessQuitContext) -> Bool {
        if pid == context.paseoSupervisorPID { return true }
        guard let app = executablePath.flatMap(outermostAppPath) else { return false }
        return context.bundleIdentifier(app) == PaseoDeepLink.appBundleIdentifier
    }

    /// `/Applications/Foo.app/Contents/Frameworks/Foo Helper.app/…` → `/Applications/Foo.app`.
    public static func outermostAppPath(_ path: String) -> String? {
        let components = (path as NSString).standardizingPath.split(separator: "/", omittingEmptySubsequences: true)
        guard let index = components.firstIndex(where: { $0.lowercased().hasSuffix(".app") }) else { return nil }
        return "/" + components[...index].joined(separator: "/")
    }

    public static func eligibility(in tree: ProcessTree, context: ProcessQuitContext) -> [ProcessID: ProcessQuitEligibility] {
        var result: [ProcessID: ProcessQuitEligibility] = [:]
        for root in tree.roots {
            _ = visit(root, agent: nil, insidePaseo: false, insidePare: false, context: context, into: &result)
        }
        return result
    }

    private struct Contents {
        var pare = false
        var paseoAgent = false
    }

    private static func visit(
        _ node: ProcessNode,
        agent: UUID?,
        insidePaseo: Bool,
        insidePare: Bool,
        context: ProcessQuitContext,
        into result: inout [ProcessID: ProcessQuitEligibility]
    ) -> Contents {
        let ownBlock = block(pid: node.id.pid, executablePath: node.executablePath, context: context)
        let isPare = ownBlock == .pare
        let agentHere = node.paseoAgent?.id ?? agent
        let paseoHere = insidePaseo || agentHere != nil || isPaseo(pid: node.id.pid, executablePath: node.executablePath, context: context)

        var below = Contents()
        for child in node.children {
            let contents = visit(child, agent: agentHere, insidePaseo: paseoHere, insidePare: insidePare || isPare, context: context, into: &result)
            below.pare = below.pare || contents.pare
            below.paseoAgent = below.paseoAgent || contents.paseoAgent
        }

        if let ownBlock {
            result[node.id] = .blocked(ownBlock)
        } else if insidePare {
            result[node.id] = .blocked(.startedByPare)
        } else if below.pare {
            result[node.id] = .blocked(.runsPare)
        } else if paseoHere {
            result[node.id] = .viaPaseo(agentID: agentHere)
        } else if below.paseoAgent {
            result[node.id] = .blocked(.runsPaseoAgents)
        } else {
            result[node.id] = .allowed
        }
        return Contents(pare: isPare || below.pare, paseoAgent: node.paseoAgent != nil || below.paseoAgent)
    }
}
