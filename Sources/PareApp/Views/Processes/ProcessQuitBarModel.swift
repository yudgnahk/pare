import Foundation

/// What the floating quit bar says and offers. Pure, so every warning, button and key can be tested.
struct ProcessQuitBarModel: Equatable {
    enum State: Equatable {
        case selected(names: [String], memoryBytes: UInt64)
        case ask(ProcessQuitRequest)
        case quitting(ProcessQuitProgress)
        case askForce(ProcessQuitRequest)
        case result(ProcessQuitResult)
    }

    enum Tone {
        case neutral, success, warning, review
    }

    enum Action: Hashable {
        case clear, ask, cancel, quit, forceQuit, wait, done
    }

    enum Key: Hashable {
        case escape, returnKey, commandDelete
    }

    struct Button: Equatable {
        let action: Action
        let title: String
        var isEnabled = true
        var keys: Set<Key> = []

        /// Ends processes, so it takes a deliberate click and never a key.
        var isDestructive: Bool { action == .quit || action == .forceQuit }

        /// How long the button takes no mouse click after its question appears. `Force Quit` comes by itself, seconds later,
        /// where the waiting button was.
        var clickDelay: TimeInterval { action == .forceQuit ? 1 : ClickArming.delay }
    }

    static let maxListedNames = 5

    let title: String
    /// The end of `title` that is reclaimable memory.
    var amount: String?
    var names: String?
    /// The warning, or what went wrong; never cut.
    var detail: String?
    /// Why a button is off.
    var note: String?
    var help = ""
    var tone: Tone = .neutral
    let buttons: [Button]

    init(_ state: State, busyLabel: String? = nil) {
        switch state {
        case .selected(let names, let bytes): self = .selected(names, bytes, note: busyLabel.map(TaskBusyText.waiting(for:)))
        case .ask(let request): self = .ask(request, note: busyLabel.map(TaskBusyText.waiting(for:)))
        case .quitting(let progress): self = .quitting(progress)
        case .askForce(let request): self = .askForce(request, note: busyLabel.map(TaskBusyText.waiting(for:)))
        case .result(let result): self = .result(result)
        }
    }

    private init(
        title: String, amount: String? = nil, names: String? = nil, detail: String? = nil, note: String? = nil,
        help: String = "", tone: Tone = .neutral, buttons: [Button]
    ) {
        self.title = title
        self.amount = amount
        self.names = names
        self.detail = detail
        self.note = note
        self.help = help
        self.tone = tone
        self.buttons = buttons
    }

    func button(for key: Key) -> Button? {
        buttons.first { $0.isEnabled && $0.keys.contains(key) }
    }

    /// Everything the bar says, as sentences.
    var spokenText: String {
        [title, names, detail, note].compactMap { $0 }.map { text in
            text.last.map { ".?!…".contains($0) } ?? true ? text : text + "."
        }.joined(separator: " ")
    }
}

// MARK: - States

private extension ProcessQuitBarModel {
    static func selected(_ names: [String], _ bytes: UInt64, note: String?) -> ProcessQuitBarModel {
        let amount = ProcessFormat.memory(bytes)
        return ProcessQuitBarModel(
            title: "\(names.count) selected · \(amount)", amount: amount, names: listed(names), note: note,
            help: names.joined(separator: ", "),
            buttons: [
                Button(action: .clear, title: "Clear", keys: [.escape]),
                Button(action: .ask, title: "Quit…", isEnabled: note == nil, keys: [.commandDelete])
            ]
        )
    }

    static func ask(_ request: ProcessQuitRequest, note: String?) -> ProcessQuitBarModel {
        let names = request.targets.map(\.name)
        let short = inTitle(names)
        return ProcessQuitBarModel(
            title: "Quit \(short ?? "\(names.count) processes")?", names: short == nil ? listed(names) : nil,
            detail: "Unsaved work may be lost. " + memoryLine(request), note: note,
            help: help(request), tone: .warning,
            buttons: [
                cancel, Button(action: .quit, title: names.count == 1 ? "Quit" : "Quit \(names.count)", isEnabled: note == nil)
            ]
        )
    }

    static func askForce(_ request: ProcessQuitRequest, note: String?) -> ProcessQuitBarModel {
        let names = request.targets.map(\.name)
        let isOne = names.count == 1
        return ProcessQuitBarModel(
            title: "\(isOne ? names[0] : "\(names.count)") didn't quit", names: isOne ? nil : listed(names),
            detail: "Force quit loses \(isOne ? "its" : "their") unsaved work.", note: note,
            help: help(request), tone: .review,
            buttons: [cancel, Button(action: .forceQuit, title: "Force Quit", isEnabled: note == nil)]
        )
    }

    static func quitting(_ progress: ProcessQuitProgress) -> ProcessQuitBarModel {
        let names = progress.targets.map(\.name)
        let isOne = names.count == 1
        return ProcessQuitBarModel(
            title: "\(progress.isForced ? "Force quitting" : "Quitting") \(isOne ? names[0] : "\(names.count)")…",
            detail: "Waiting up to \(progress.waitSeconds) seconds for \(isOne ? "it" : "them") to close.",
            help: names.joined(separator: ", "),
            buttons: [Button(action: .wait, title: "Quitting", isEnabled: false)]
        )
    }

    static func result(_ result: ProcessQuitResult) -> ProcessQuitBarModel {
        let names = result.quitNames
        let problems = result.problems
        var title = names.isEmpty ? "Nothing was quit" : "Quit \(inTitle(names) ?? "\(names.count) processes")"
        if !names.isEmpty, let freed = result.freedBytes { title += " · about \(ProcessFormat.memory(freed)) freed" }
        let quitLine = names.isEmpty ? [] : ["Quit: " + names.joined(separator: ", ")]
        return ProcessQuitBarModel(
            title: title,
            detail: problems.first.map { problems.count == 1 ? $0 : $0 + " \(problems.count - 1) more." },
            help: (problems + quitLine).joined(separator: "\n"),
            tone: problems.isEmpty ? .success : .warning,
            buttons: [Button(action: .done, title: "Done")]
        )
    }

    static let cancel = Button(action: .cancel, title: "Cancel", keys: [.escape, .returnKey])

    static func memoryLine(_ request: ProcessQuitRequest) -> String {
        let inRAM = request.residentBytes < request.memoryBytes
            ? "\(ProcessFormat.memory(request.residentBytes)) of it in RAM now"
            // Resident memory also counts shared pages, so past the total it is no exact share of it.
            : "mostly in RAM now"
        return "Frees up to \(ProcessFormat.memory(request.memoryBytes)), \(inRAM)."
    }

    static func help(_ request: ProcessQuitRequest) -> String {
        let names = request.targets.map(\.name).joined(separator: ", ")
        return request.hasChildren ? names + "\nChild processes may stop too. Their memory is counted." : names
    }

    /// One or two names fit a title; two of the same name would read like a mistake.
    static func inTitle(_ names: [String]) -> String? {
        guard names.count <= 2, Set(names).count == names.count else { return nil }
        return names.joined(separator: " and ")
    }

    static func listed(_ names: [String]) -> String {
        let more = names.count - maxListedNames
        return (names.prefix(maxListedNames) + (more > 0 ? ["and \(more) more"] : [])).joined(separator: ", ")
    }
}

// MARK: - VoiceOver

extension ProcessQuitBarModel.State {
    struct Announcement: Equatable {
        /// A question keeps its key while a sample takes targets out of it.
        let key: String
        let text: String
    }

    /// Only a new question and a result are announced.
    var announcement: Announcement? {
        let spoken = ProcessQuitBarModel(self).spokenText
        switch self {
        case .selected, .quitting: return nil
        case .ask(let request), .askForce(let request):
            return Announcement(key: request.id.uuidString, text: spoken + " Cancel is the default.")
        case .result: return Announcement(key: spoken, text: spoken)
        }
    }

    /// The open question, if the bar shows one.
    var questionID: UUID? {
        switch self {
        case .ask(let request), .askForce(let request): return request.id
        case .selected, .quitting, .result: return nil
        }
    }
}
