import Foundation
import PareCore

/// One visible line of the outline.
struct ProcessRow: Identifiable, Equatable {
    let node: ProcessNode
    let depth: Int
    let isExpanded: Bool
    var parentPath: String? = nil

    var id: ProcessID { node.id }
    var hasChildren: Bool { !node.children.isEmpty }

    /// Depth-first rows, descending only into expanded nodes.
    static func flatten(
        _ nodes: [ProcessNode], expanded: Set<ProcessID>, depth: Int = 0, parentPath: String? = nil
    ) -> [ProcessRow] {
        nodes.flatMap { node -> [ProcessRow] in
            let isExpanded = expanded.contains(node.id)
            let row = ProcessRow(node: node, depth: depth, isExpanded: isExpanded, parentPath: parentPath)
            guard isExpanded else { return [row] }
            return [row] + flatten(node.children, expanded: expanded, depth: depth + 1, parentPath: node.executablePath)
        }
    }
}

enum ProcessIconSource: Equatable, Sendable {
    /// Path of the outermost `.app`.
    case app(path: String)
    /// Same app as the parent row, which already shows the icon.
    case sameAppAsParent
    case symbol(String)

    static let fallbackSymbol = "terminal"

    static func make(name: String, executablePath: String?, parentPath: String?) -> ProcessIconSource {
        guard let app = executablePath.flatMap(ProcessQuitPolicy.outermostAppPath) else {
            let symbol = OwnerIcon.symbol(forName: name)
            return .symbol(symbol == OwnerIcon.unknownSymbol ? fallbackSymbol : symbol)
        }
        return parentPath.flatMap(ProcessQuitPolicy.outermostAppPath) == app ? .sameAppAsParent : .app(path: app)
    }
}

/// One scale for every row, so bars compare; the floors keep a quiet Mac from showing full ones.
struct ProcessBarScale: Equatable, Sendable {
    static let memoryFloorDivisor: UInt64 = 8
    /// One whole core.
    static let cpuFloorPercent = 100.0

    let memoryBytes: UInt64
    let cpuPercent: Double

    init(tree: ProcessTree, physicalBytes: UInt64?) {
        let heaviest = tree.roots.map(\.branchFootprintBytes).max() ?? 0
        memoryBytes = max(heaviest, (physicalBytes ?? 0) / Self.memoryFloorDivisor)
        cpuPercent = max(tree.roots.compactMap(\.branchCPUPercent).max() ?? 0, Self.cpuFloorPercent)
    }

    func memoryFraction(_ bytes: UInt64) -> Double {
        memoryBytes == 0 ? 0 : min(Double(bytes) / Double(memoryBytes), 1)
    }

    func cpuFraction(_ percent: Double?) -> Double {
        min(max(percent ?? 0, 0) / cpuPercent, 1)
    }
}

/// The one thing said after a row's name.
enum ProcessRowContext: Equatable, Sendable {
    case paseo(project: String?, activity: PaseoActivity?)
    case quiet(String)

    enum PaseoActivity: Equatable, Sendable {
        /// Paseo's own word, e.g. "running".
        case status(String)
        case idle(String)
    }

    static func make(_ node: ProcessNode, now: Date) -> ProcessRowContext? {
        guard let agent = node.paseoAgent else {
            return ProcessFormat.quiet(node.branchQuietSeconds).map(ProcessRowContext.quiet)
        }
        let idle = agent.idleSeconds(now: now).map { PaseoActivity.idle("idle " + ProcessFormat.duration($0)) }
        return .paseo(project: agent.projectName, activity: idle ?? agent.lastStatus.map(PaseoActivity.status))
    }

    var projectName: String? {
        guard case .paseo(let project, _) = self else { return nil }
        return project
    }

    /// "running", "idle 41 min" or "quiet 47 min".
    var stateText: String? {
        switch self {
        case .quiet(let text), .paseo(_, .idle(let text)?), .paseo(_, .status(let text)?): return text
        case .paseo(_, nil): return nil
        }
    }

    var stateHelp: String? {
        switch self {
        case .quiet: return "No CPU use while this tab was open."
        case .paseo(_, .idle?): return "Idle in Paseo."
        case .paseo: return nil
        }
    }

    var isRunning: Bool { self == .paseo(project: projectName, activity: .status("running")) }
}

/// A row as drawn: texts are formatted at sample time, so an unchanged row costs nothing.
struct ProcessRowModel: Identifiable, Equatable, Sendable {
    let id: ProcessID
    let depth: Int
    let name: String
    let icon: ProcessIconSource
    let hasChildren: Bool
    let isExpanded: Bool
    /// Processes in a branch, itself and hidden ones included; nil when it is alone.
    let processCount: Int?
    let context: ProcessRowContext?
    let memoryText: String
    let cpuText: String
    let memoryFraction: Double
    let cpuFraction: Double
    /// At least one whole core.
    let isCPUHot: Bool
    /// False until a second sample.
    let hasCPUReading: Bool
    let accessibilityLabel: String
    let accessibilityValue: String
    let helpText: String
    let eligibility: ProcessQuitEligibility?
    let isSelected: Bool
    /// The quit bar asks about it, ticked or not.
    let isQuitTarget: Bool
    /// Shown only because a match sits under it.
    let isSearchContext: Bool
    /// An agent that can be opened in Paseo.
    let opensInPaseo: Bool
    let canReveal: Bool

    var canQuit: Bool { eligibility == .allowed }

    var countText: String? { processCount.map { "\($0) processes" } }

    /// Why it can't be quit from Pare; nil when it can.
    var lockReason: String? { eligibility?.lockReason }
    var lockHelp: String? { eligibility?.lockHelp }

    init(
        _ row: ProcessRow, eligibility: ProcessQuitEligibility?, isSelected: Bool = false, isQuitTarget: Bool = false,
        isSearchContext: Bool = false, canOpenPaseo: Bool = false, hiddenBelow: Int = 0, scale: ProcessBarScale, now: Date
    ) {
        let node = row.node
        id = node.id
        depth = row.depth
        name = node.name
        icon = .make(name: node.name, executablePath: node.executablePath, parentPath: row.parentPath)
        hasChildren = row.hasChildren
        isExpanded = row.isExpanded
        processCount = node.descendantCount > 0 ? node.descendantCount + 1 : nil
        let context = ProcessRowContext.make(node, now: now)
        self.context = context
        let branch = ProcessFormat.Usage(branchOf: node)
        memoryText = branch.memory
        cpuText = branch.cpu
        memoryFraction = scale.memoryFraction(node.branchFootprintBytes)
        cpuFraction = scale.cpuFraction(node.branchCPUPercent)
        isCPUHot = (node.branchCPUPercent ?? 0) >= ProcessBarScale.cpuFloorPercent
        hasCPUReading = node.branchCPUPercent != nil
        accessibilityLabel = [node.name, context?.projectName].compactMap { $0 }.joined(separator: ", ")
        accessibilityValue = ProcessFormat.spokenRow(row, branch: branch, context: context, lock: eligibility?.lockHelp)
        helpText = ProcessFormat.help(row, branch: branch, context: context, hiddenBelow: hiddenBelow, lock: eligibility?.lockHelp)
        self.eligibility = eligibility
        self.isSelected = isSelected
        self.isQuitTarget = isQuitTarget
        self.isSearchContext = isSearchContext
        opensInPaseo = canOpenPaseo && node.paseoAgent != nil
        canReveal = node.executablePath != nil
    }
}

extension ProcessQuitEligibility {
    var lockReason: String? {
        switch self {
        case .allowed: return nil
        case .blocked(let block): return block.reason
        case .viaPaseo: return ProcessQuitBlock.paseo.reason
        }
    }

    /// The reason as a sentence of its own.
    var lockHelp: String? {
        guard case .blocked(let block) = self else { return lockReason }
        return "Can't quit: " + block.reason
    }
}

enum ProcessFormat {
    static let memoryHelp = "Memory as Activity Monitor shows it, including compressed and swapped pages."
    static let cpuHelp = "100% is one core."
    static let unmeasuredCPU = "—"

    /// One process's or branch's numbers as text, formatted once for the columns, the tooltip and VoiceOver.
    struct Usage: Equatable {
        let memory: String
        let resident: String
        let cpu: String

        init(branchOf node: ProcessNode) {
            memory = ProcessFormat.memory(node.branchFootprintBytes)
            resident = ProcessFormat.memory(node.branchResidentBytes)
            cpu = ProcessFormat.cpu(node.branchCPUPercent)
        }

        init(ownOf node: ProcessNode) {
            memory = ProcessFormat.memory(node.footprintBytes)
            resident = ProcessFormat.memory(node.residentBytes)
            cpu = ProcessFormat.cpu(node.cpuPercent)
        }

        var line: String { "\(memory), \(resident) in RAM now, CPU \(cpu)" }
    }

    static func processes(_ count: Int) -> String {
        count == 1 ? "1 process" : "\(count) processes"
    }

    static func memory(_ bytes: UInt64) -> String {
        ScanReportPresenter.formatMemory(Int64(clamping: bytes))
    }

    /// Quiet time is shown only once it says something: two minutes without CPU.
    static let minQuietSeconds: Double = 120

    /// "quiet 7 min" for a branch quiet at least `minQuietSeconds`.
    static func quiet(_ seconds: Double?) -> String? {
        guard let seconds, seconds >= minQuietSeconds else { return nil }
        return "quiet " + duration(seconds)
    }

    /// "<1 min", "52 min", "3 h", "2 d".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes < 1 { return "<1 min" }
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 24 * 60 { return "\(minutes / 60) h" }
        return "\(minutes / (24 * 60)) d"
    }

    /// VoiceOver value for a row's numbers: "Memory 1.2 GB, 800 MB in RAM now, CPU 3.2%".
    static func accessibilityValue(_ branch: Usage) -> String {
        let cpuText = branch.cpu == unmeasuredCPU ? "not measured yet" : branch.cpu
        return "Memory \(branch.memory), \(branch.resident) in RAM now, CPU \(cpuText)"
    }

    /// The numbers, then what the row shows without words: its state, level, branch and lock.
    static func spokenRow(_ row: ProcessRow, branch: Usage, context: ProcessRowContext?, lock: String?) -> String {
        let below = row.node.descendantCount
        let count = below > 0 ? processes(below + 1) : nil
        let disclosure = row.hasChildren ? (row.isExpanded ? "expanded" : "collapsed") : nil
        return [accessibilityValue(branch), context?.stateText, "level \(row.depth + 1)", count, disclosure, lock]
            .compactMap { $0 }.joined(separator: ", ")
    }

    /// Repeats the project and state, which a narrow row leaves out.
    static func help(
        _ row: ProcessRow, branch: Usage, context: ProcessRowContext?, hiddenBelow: Int = 0, lock: String?
    ) -> String {
        let node = row.node
        let isAlone = node.descendantCount == 0
        // Alone, its own numbers are its branch's.
        let own = isAlone ? branch : Usage(ownOf: node)
        let state = [context?.projectName, context?.stateText].compactMap { $0 }.joined(separator: " · ")
        return [
            "\(node.executableName) · PID \(node.id.pid)",
            state.isEmpty ? nil : state,
            "This process: \(own.line)",
            isAlone ? nil : "With its \(node.descendantCount) child processes: \(branch.line)",
            hiddenBelow > 0 ? "Not listed under it: \(processes(hiddenBelow)) of macOS." : nil,
            lock
        ].compactMap { $0 }.joined(separator: "\n")
    }

    /// "—" until a second sample makes CPU measurable.
    static func cpu(_ percent: Double?) -> String {
        guard let percent else { return unmeasuredCPU }
        return percent < 0.1 ? "0%" : String(format: percent < 10 ? "%.1f%%" : "%.0f%%", percent)
    }
}
