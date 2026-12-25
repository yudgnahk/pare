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
}

/// A row as drawn: texts are formatted at sample time, so an unchanged row costs nothing.
struct ProcessRowModel: Identifiable, Equatable, Sendable {
    let id: ProcessID
    let depth: Int
    let name: String
    let icon: ProcessIconSource
    let hasChildren: Bool
    let isExpanded: Bool
    /// "12 processes" on a branch, itself included.
    let countText: String?
    let context: ProcessRowContext?
    let memoryText: String
    let residentText: String
    let cpuText: String
    let memoryFraction: Double
    let cpuFraction: Double
    /// At least one whole core.
    let isCPUHot: Bool
    let accessibilityValue: String
    let helpText: String
    let eligibility: ProcessQuitEligibility?
    let isSelected: Bool
    /// Shown only because a match sits under it.
    let isSearchContext: Bool
    /// An agent that can be opened in Paseo.
    let opensInPaseo: Bool
    let canReveal: Bool

    var canQuit: Bool { eligibility == .allowed }

    /// Why it can't be quit from Pare; nil when it can.
    var lockReason: String? { eligibility.flatMap(\.lockReason) }

    init(
        _ row: ProcessRow, eligibility: ProcessQuitEligibility?, isSelected: Bool = false, isSearchContext: Bool = false,
        canOpenPaseo: Bool = false, scale: ProcessBarScale, now: Date
    ) {
        let node = row.node
        id = node.id
        depth = row.depth
        name = node.name
        icon = .make(name: node.name, executablePath: node.executablePath, parentPath: row.parentPath)
        hasChildren = row.hasChildren
        isExpanded = row.isExpanded
        countText = row.hasChildren ? "\(node.descendantCount + 1) processes" : nil
        context = .make(node, now: now)
        let branch = ProcessFormat.Usage(branchOf: node)
        memoryText = branch.memory
        residentText = branch.resident
        cpuText = branch.cpu
        memoryFraction = scale.memoryFraction(node.branchFootprintBytes)
        cpuFraction = scale.cpuFraction(node.branchCPUPercent)
        isCPUHot = (node.branchCPUPercent ?? 0) >= ProcessBarScale.cpuFloorPercent
        accessibilityValue = ProcessFormat.accessibilityValue(branch)
        helpText = ProcessFormat.help(node, branch: branch, hasChildren: row.hasChildren)
        self.eligibility = eligibility
        self.isSelected = isSelected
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
}

enum ProcessFormat {
    static let memoryHelp = "Memory as Activity Monitor shows it, including compressed and swapped pages."
    static let residentHelp = "In RAM right now; shared pages count in every process using them."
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

        var line: String { "\(memory), \(resident) resident, CPU \(cpu)" }
    }

    static func memory(_ bytes: UInt64) -> String {
        ScanReportPresenter.formatMemory(Int64(clamping: bytes))
    }

    /// Quiet time is shown only once it says something: two minutes without CPU.
    static let minQuietSeconds: Double = 120

    /// "0% CPU · 7 min" for a branch quiet at least `minQuietSeconds`.
    static func quiet(_ seconds: Double?) -> String? {
        guard let seconds, seconds >= minQuietSeconds else { return nil }
        return "0% CPU · " + duration(seconds)
    }

    /// "<1 min", "52 min", "3 h", "2 d".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes < 1 { return "<1 min" }
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 24 * 60 { return "\(minutes / 60) h" }
        return "\(minutes / (24 * 60)) d"
    }

    /// VoiceOver value for a row's numbers: "Memory 1.2 GB, resident 800 MB, CPU 3.2%".
    static func accessibilityValue(_ branch: Usage) -> String {
        let cpuText = branch.cpu == unmeasuredCPU ? "not measured yet" : branch.cpu
        return "Memory \(branch.memory), resident \(branch.resident), CPU \(cpuText)"
    }

    static func help(_ node: ProcessNode, branch: Usage, hasChildren: Bool) -> String {
        // A leaf's own numbers are its branch's.
        let own = hasChildren ? Usage(ownOf: node) : branch
        let process = "\(node.executableName) · PID \(node.id.pid)\nThis process: \(own.line)"
        return hasChildren ? process + "\nWith its \(node.descendantCount) child processes: \(branch.line)" : process
    }

    /// "—" until a second sample makes CPU measurable.
    static func cpu(_ percent: Double?) -> String {
        guard let percent else { return unmeasuredCPU }
        return percent < 0.1 ? "0%" : String(format: percent < 10 ? "%.1f%%" : "%.0f%%", percent)
    }
}
