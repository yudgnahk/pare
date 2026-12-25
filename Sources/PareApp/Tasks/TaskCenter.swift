import Combine
import Foundation

/// Mirror of every task for the shell and the sidebar, and the answer to "is something running".
@MainActor
final class TaskCenter: ObservableObject {
    /// The task that holds each destination's slot.
    @Published private(set) var statuses: [AppDestination: TaskStatus] = [:]
    @Published private(set) var pages: [AppDestination: SubPage] = [:]
    @Published private(set) var activities: [AppDestination: PageActivity] = [:]
    /// The one task in Progress, with or without a slot.
    @Published private(set) var running: TaskStatus?
    @Published private(set) var notice: ShellNotice?
    /// Work that moves files but has no task screen yet; the store feeds it.
    @Published private(set) var outsideWork: String?
    /// Set by `TaskQuitGuard` only.
    @Published private(set) var quitQuestion: QuitQuestion?
    /// A destination every window should show; the center itself never changes a selection.
    let revealRequests = PassthroughSubject<AppDestination, Never>()

    private struct Attachment {
        let token: Int
        weak var flow: (any TaskFlow)?
        var status: TaskStatus?
    }

    /// In attach order, which decides who gets a free slot.
    private var attachments: [Attachment] = []
    private var owners: [AppDestination: Int] = [:]
    private var subscriptions: [Int: AnyCancellable] = [:]
    private var nextToken = 0
    /// Errors that a newer notice covers before the user closed them; the newest comes back first.
    private var coveredErrors: [ShellNotice] = []
    private var announcedNotices: Set<UUID> = []

    // MARK: - Flows

    /// Mirrors the flow's status from now on; the flow is held weakly.
    func attach(_ flow: any TaskFlow) {
        guard !attachments.contains(where: { $0.flow === flow }) else { return }
        let token = nextToken
        nextToken += 1
        // Listed before subscribing: a publisher may send its status inside `sink`.
        attachments = attachments + [Attachment(token: token, flow: flow, status: nil)]
        let subscription = flow.taskStatus.sink(
            receiveCompletion: { [weak self] _ in self?.detach(token) },
            receiveValue: { [weak self] status in self?.receive(status, from: token) }
        )
        guard attachments.contains(where: { $0.token == token }) else { return }
        subscriptions = subscriptions.merging([token: subscription]) { _, new in new }
    }

    func route(for destination: AppDestination) -> DetailRoute? {
        if let status = statuses[destination] { return .task(status.kind) }
        return pages[destination].map(DetailRoute.page)
    }

    func flow(for destination: AppDestination) -> (any TaskFlow)? {
        guard let token = owners[destination] else { return nil }
        return attachments.first { $0.token == token }?.flow
    }

    /// Nil when the asker may start work now; else the label of the task in Progress, or of Homebrew work without one.
    /// Only the asker's own task is excused.
    func busyLabel(excluding asker: (any TaskFlow)?) -> String? {
        attachments.first { $0.status?.phase == .progress && (asker == nil || $0.flow !== asker) }?.status?.label ?? homebrewWork
    }

    /// Homebrew at work without a task in Progress; it can change any app, so everything waits for it.
    var homebrewWork: String? { activities[.homebrew]?.label }

    /// Everything that a quit from outside would cut: tasks, work without a screen, and Homebrew's.
    var workCutByQuitting: String? {
        running?.label ?? outsideWork ?? homebrewWork
    }

    /// Back and Esc of a task screen; a task in Progress can't be left.
    func leaveTask(in destination: AppDestination) {
        guard let status = statuses[destination], status.phase != .progress else { return }
        flow(for: destination)?.leaveTask()
    }

    /// The shell calls this when the user comes back to a destination.
    func didReturn(to destination: AppDestination) {
        guard statuses[destination]?.phase == .review else { return }
        flow(for: destination)?.refreshReview()
    }

    // MARK: - Sub-pages, activity, notice

    /// A task in the same slot covers the page until it ends.
    func open(_ page: SubPage, in destination: AppDestination) {
        guard pages[destination] != page else { return }
        pages = pages.merging([destination: page]) { _, new in new }
    }

    func closePage(in destination: AppDestination) {
        guard pages[destination] != nil else { return }
        pages = pages.filter { $0.key != destination }
    }

    func setActivity(_ activity: PageActivity?, for destination: AppDestination) {
        guard activities[destination] != activity else { return }
        let others = activities.filter { $0.key != destination }
        activities = activity.map { others.merging([destination: $0]) { _, new in new } } ?? others
    }

    func setOutsideWork(_ label: String?) {
        guard outsideWork != label else { return }
        outsideWork = label
    }

    func reveal(_ destination: AppDestination) {
        revealRequests.send(destination)
    }

    /// The newest notice is on top; an error it covers comes back when it goes.
    func show(_ notice: ShellNotice) {
        guard self.notice != notice else { return }
        let unread = coveredErrors + [self.notice].compactMap { $0 }.filter(\.staysUntilRead)
        // The same failure again is one notice, not a pile of them.
        coveredErrors = unread.filter { $0.spokenText != notice.spokenText }
        self.notice = notice
    }

    func dismissNotice() {
        guard notice != nil else { return }
        notice = coveredErrors.last
        coveredErrors = coveredErrors.dropLast()
    }

    /// Once per notice, however many windows draw it; `post` is false when nothing could speak it yet.
    func announceOnce(_ notice: ShellNotice, post: (String) -> Bool) {
        guard !announcedNotices.contains(notice.id), post(notice.spokenText) else { return }
        announcedNotices = announcedNotices.union([notice.id])
    }

    // MARK: - Quitting

    func askQuit(_ question: QuitQuestion?) {
        guard question != nil || quitQuestion != nil else { return }
        quitQuestion = question
    }

    /// The quit question about the task this destination shows, in Progress or already in its Result.
    func quitQuestion(in destination: AppDestination) -> QuitQuestion? {
        guard let question = quitQuestion, let host = question.host, host.destination == destination,
              statuses[destination]?.kind == host.kind else { return nil }
        return question
    }

    /// The same question where no task screen can show it.
    var quitQuestionWithoutScreen: QuitQuestion? {
        guard let question = quitQuestion else { return nil }
        return question.host.flatMap { quitQuestion(in: $0.destination) } == nil ? question : nil
    }

    /// What the sidebar marks: a quit question needs an answer like one of the task's own.
    func markedStatus(for destination: AppDestination) -> TaskStatus? {
        guard var status = statuses[destination] else { return nil }
        if quitQuestion(in: destination)?.step.asks == true { status.needsAnswer = true }
        return status
    }

    // MARK: - Mirror

    private func receive(_ status: TaskStatus?, from token: Int) {
        attachments = attachments.map {
            $0.token == token ? Attachment(token: token, flow: $0.flow, status: status) : $0
        }
        refresh()
    }

    private func detach(_ token: Int) {
        attachments = attachments.filter { $0.token != token }
        refresh()
    }

    /// Equal values are not assigned again, so an idle shell does not re-render.
    private func refresh() {
        // A released flow can no longer be shown or left, so its task must not hold a slot.
        attachments = attachments.filter { $0.flow != nil }
        let live = Set(attachments.map(\.token))
        subscriptions = subscriptions.filter { live.contains($0.key) }

        let claims = attachments.compactMap { entry in entry.status.map { (entry.token, $0) } }
        let latest = Dictionary(uniqueKeysWithValues: claims)
        let kept = owners.filter { latest[$0.value]?.destination == $0.key }
        owners = claims.reduce(kept) { slots, claim in
            slots[claim.1.destination] != nil ? slots : slots.merging([claim.1.destination: claim.0]) { _, new in new }
        }

        let nextStatuses = owners.compactMapValues { latest[$0] }
        if nextStatuses != statuses { statuses = nextStatuses }
        let nextRunning = claims.first { $0.1.phase == .progress }?.1
        if nextRunning != running { running = nextRunning }
    }
}
