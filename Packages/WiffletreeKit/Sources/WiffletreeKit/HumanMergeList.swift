import Foundation

/// The Inbox's "Only you can merge": the open pull requests into protected branches, across a
/// host's open projects, what is known about each, and how little is known of when it was read.
/// The rule and its reasons are in `design/pull-requests.md` (part A). It never says that a pull
/// request should be merged, nor that none waits: no host fact can.
public struct HumanMergeList: Equatable, Sendable {
    /// What the list is worked out from.
    public struct Input: Sendable {
        /// The host's snapshot without closed projects; nil until the first one arrives.
        public var snapshot: Snapshot?
        /// When the snapshot was asked for.
        public var asOf: Date?
        public var hostName: String
        public var isConnected: Bool
        /// Whether the host lets this iPhone send messages.
        public var hasControl: Bool
        public var now: Date
        /// Writes a time out, such as "9:24".
        public var time: @Sendable (Date) -> String

        public init(
            snapshot: Snapshot?, asOf: Date?, hostName: String, isConnected: Bool, hasControl: Bool, now: Date,
            time: @escaping @Sendable (Date) -> String
        ) {
            self.snapshot = snapshot
            self.asOf = asOf
            self.hostName = hostName
            self.isConnected = isConnected
            self.hasControl = hasControl
            self.now = now
            self.time = time
        }
    }

    public enum Glyph: Sendable { case clock, question, warning }

    /// A pull request's row.
    public struct Row: Equatable, Identifiable, Sendable {
        /// The ticket's id.
        public let id: String
        public let projectID: String
        public let number: Int
        /// The pull request in a few words, such as "tidepool #221", or "#221" while its
        /// repository isn't known.
        let name: String
        public let title: String
        /// Such as "Tide alerts · tidepool #221 into main".
        public let place: String
        public let facts: String
        public let glyph: Glyph
        /// What it shows is known to be old.
        public let isStale: Bool
        /// A known fact speaks against merging it now, so it goes under "Don't merge yet".
        let hasProblem: Bool
        /// Its page on github.com; nil when the saved address is anything else.
        public let url: URL?
        public let canAsk: Bool

        public var githubTitle: String { isStale ? "See on GitHub" : "GitHub" }

        /// What Ask coordinator puts in the project's chat, unsent.
        public var question: String { "Is \(name) ready for me to merge?" }
    }

    /// The list from top to bottom.
    public enum Block: Equatable, Sendable {
        case heading(String, note: String?)
        case note(String)
        case line(Glyph, String)
        case box(Glyph, title: String, text: String)
        case row(Row)
        case foot(String)
    }

    /// Home's quiet row under the "Need you" card.
    public struct HomeRow: Equatable, Sendable {
        public let title: String
        public let detail: String
    }

    public let blocks: [Block]
    /// Nil before the first snapshot, and when none is saved and nothing is known to be missing.
    public let home: HomeRow?

    public var rows: [Row] {
        blocks.compactMap { if case .row(let row) = $0 { row } else { nil } }
    }

    public init(_ input: Input) {
        guard let snapshot = input.snapshot else {
            blocks = [.heading(Self.title, note: "not known"), .note("Not known until \(input.hostName) answers.")]
            home = nil
            return
        }
        let builder = Builder(input, snapshot)
        blocks = builder.blocks
        home = builder.home
    }

    static let title = "Only you can merge"

    /// "Not connected to Studio Mac", for the whole Inbox; nil while connected or before the
    /// first snapshot.
    public static func disconnected(_ input: Input) -> (title: String, text: String)? {
        guard !input.isConnected, let asOf = input.asOf else { return nil }
        let age = Self.age(of: asOf, at: input.now)
        return (
            "Not connected to \(input.hostName)",
            "This is the Inbox as of \(input.time(asOf)) (\(age)). Things may have changed since."
        )
    }

    static func age(of date: Date, at now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        return switch minutes {
        case ..<1: "less than 1 min ago"
        case ..<60: "\(minutes) min ago"
        case ..<(48 * 60): "\(minutes / 60) h ago"
        default: "\(minutes / (24 * 60)) days ago"
        }
    }
}

/// How old a repository's pull requests are known to be. `worked` proves only that a check worked,
/// never that a pull request was read.
enum RepositoryFreshness: Equatable {
    case worked(Date)
    case failed(last: Date?, next: Date?, error: String)
    case old(since: Date)
    /// No check since the host started.
    case notChecked
    /// The host seems to have checked in the future, so its clock says nothing.
    case clockAhead
    /// The host is too old to say.
    case notSaid
    case notOnGitHub

    /// A check older than this says that its repository's pull requests are old.
    static let limit: TimeInterval = 10 * 60

    init(of repositoryID: String, in snapshot: Snapshot, at now: Date) {
        guard let checks = snapshot.pullRequestChecks else { self = .notSaid; return }
        guard let check = checks.first(where: { $0.repositoryID == repositoryID }) else { self = .notChecked; return }
        let checkedAt = check.checkedAt.map(Date.init(milliseconds:))
        if !check.watched {
            self = .notOnGitHub
        } else if let error = check.error {
            let next = check.nextAt.map(Date.init(milliseconds:))
            self = .failed(last: checkedAt.flatMap { $0 <= now ? $0 : nil }, next: next.flatMap { $0 > now ? $0 : nil }, error: error)
        } else if let checkedAt {
            self = checkedAt > now ? .clockAhead : now.timeIntervalSince(checkedAt) > Self.limit ? .old(since: checkedAt) : .worked(checkedAt)
        } else {
            self = .notChecked
        }
    }

    var hasWorked: Bool {
        if case .worked = self { true } else { false }
    }
}

extension Date {
    init(milliseconds: Int64) {
        self.init(timeIntervalSince1970: TimeInterval(milliseconds) / 1000)
    }
}

/// Works the list out from one snapshot, which leaves most finished tickets out. The host's
/// archive has them, but it is too large to read here, so only `meFacts` names theirs.
private struct Builder {
    typealias Row = HumanMergeList.Row
    typealias Block = HumanMergeList.Block

    /// A pull request of the list, with the repository it belongs to when that is known.
    private struct Entry {
        let row: Row
        let repositoryID: String?
    }

    /// A repository watched now, or with rows.
    private struct Watched {
        let name: String
        let freshness: RepositoryFreshness
        let entries: [Entry]
    }

    private let input: HumanMergeList.Input
    private let snapshot: Snapshot
    /// By id, the coordinators of the open projects, archived ones too.
    private let coordinators: [String: Session]
    /// The snapshot's tickets of the open projects.
    private let tickets: [Ticket]
    private let ticketsByID: [String: Ticket]
    /// The tickets on the host's own list, which holds finished ones too.
    private let onHostsList: Set<String>
    private var entries: [Entry] = []
    /// Open pull requests whose base may be protected, by repository.
    private var maybeProtected: [String: [PullRequest]] = [:]
    private var watched: [Watched] = []

    init(_ input: HumanMergeList.Input, _ snapshot: Snapshot) {
        self.input = input
        self.snapshot = snapshot
        let coordinators = Dictionary(
            snapshot.sessions.filter { $0.role == .projectOrchestrator }.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        self.coordinators = coordinators
        tickets = snapshot.tickets.filter { coordinators[$0.coordinatorID] != nil }
        ticketsByID = Dictionary(snapshot.tickets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        onHostsList = Set(snapshot.projects.flatMap { snapshot.meFacts?[$0.id]?.merges ?? [] }.map(\.ticketID))
        findEntries()
        findWatched()
    }

    // MARK: - Which pull requests

    private mutating func findEntries() {
        for project in snapshot.projects {
            for ticket in tickets where coordinators[ticket.coordinatorID]?.projectID == project.id {
                guard let pullRequest = ticket.pullRequest, pullRequest.state == .open else { continue }
                let repository = repository(ticket.repositoryID)
                if onHostsList.contains(ticket.id) || repository?.protects(pullRequest.base) == true {
                    entries.append(Entry(row: row(ticket, pullRequest, in: project), repositoryID: ticket.repositoryID))
                } else if repository?.hasReadProtection != true {
                    maybeProtected[ticket.repositoryID ?? "", default: []].append(pullRequest)
                }
            }
            for merge in snapshot.meFacts?[project.id]?.merges ?? [] where ticketsByID[merge.ticketID] == nil {
                entries.append(Entry(row: row(merge, in: project), repositoryID: nil))
            }
        }
    }

    private func row(_ ticket: Ticket, _ pullRequest: PullRequest, in project: Project) -> Row {
        let parent = ticket.stackedOn.flatMap { ticketsByID[$0] }
        let problems = ticket.problems(of: pullRequest, stackParent: parent)
        let isStale = !input.isConnected || !isWatched(ticket) || !freshness(ticket.repositoryID).hasWorked
        var phrases = problems.map(\.phrase)
        if !phrases.isEmpty && !ticket.isOpen { phrases.append("its ticket is \(ticket.state.rawValue)") }
        let facts: String
        if isStale {
            let last = ["open", pullRequest.checksPhrase] + phrases.filter { phrase in
                !problems.contains { $0.isAboutChecks && $0.phrase == phrase }
            }
            let review = problems.isEmpty && ticket.verification?.outcome == .blocked ? "\(ticket.reviewWords). " : ""
            let when = input.isConnected ? "When is unknown." : "When it was read is unknown."
            facts = "Last saved: \(last.joined(separator: ", ")). \(review)\(when)"
        } else if problems.isEmpty {
            facts = "\(ticket.reviewWords), \(pullRequest.checksPhrase). Not said whether it's ready."
        } else {
            facts = phrases.map { "\($0.uppercasingFirst)." }.joined(separator: " ")
        }
        let url = pullRequest.githubURL
        let name = repository(ticket.repositoryID).map { "\($0.name) #\(pullRequest.number)" } ?? "#\(pullRequest.number)"
        return Row(
            id: ticket.id, projectID: project.id, number: pullRequest.number, name: name, title: ticket.title,
            place: "\(project.name) · \(name) into \(pullRequest.base)",
            facts: url == nil ? "\(facts) Its saved address isn't a GitHub pull request, so it can't be opened here." : facts,
            glyph: isStale ? .clock : problems.isEmpty ? .question : .warning,
            isStale: isStale, hasProblem: !problems.isEmpty, url: url,
            canAsk: canAsk && !isStale
        )
    }

    /// A finished ticket's pull request, of which the host's list holds only the number and base:
    /// no repository, so no address to open it at, and no fact that could say "not yet".
    private func row(_ merge: HumanMerge, in project: Project) -> Row {
        Row(
            id: merge.ticketID, projectID: project.id, number: merge.number, name: "#\(merge.number)",
            title: "Pull request #\(merge.number)", place: "\(project.name) · #\(merge.number) into \(merge.base)",
            facts: "Its ticket is finished; only its number is known here. "
                + (input.isConnected ? "Not said whether it's ready." : "When it was read is unknown."),
            glyph: input.isConnected ? .question : .clock, isStale: !input.isConnected, hasProblem: false, url: nil, canAsk: canAsk
        )
    }

    private var canAsk: Bool { input.isConnected && input.hasControl }

    // MARK: - What is watched

    /// The host reads a ticket's pull request while its coordinator isn't archived and it is open,
    /// or finished with its saved pull request open.
    private func isWatched(_ ticket: Ticket) -> Bool {
        guard let coordinator = coordinators[ticket.coordinatorID], !coordinator.archived else { return false }
        return ticket.isOpen || ticket.pullRequest?.state == .open
    }

    /// A repository the host stopped watching keeps its old check, which says nothing, so only
    /// those watched now count, and those of the rows.
    private mutating func findWatched() {
        let ids = tickets.filter(isWatched).compactMap(\.repositoryID) + entries.compactMap(\.repositoryID)
        var seen: Set<String> = []
        watched = ids.filter { seen.insert($0).inserted }.map { id in
            Watched(
                name: repository(id)?.name ?? "A repository", freshness: freshness(id),
                entries: entries.filter { $0.repositoryID == id }
            )
        }
    }

    private func repository(_ id: String?) -> Repository? {
        snapshot.repositories.first { $0.id == id }
    }

    private func freshness(_ repositoryID: String?) -> RepositoryFreshness {
        RepositoryFreshness(of: repositoryID ?? "", in: snapshot, at: input.now)
    }

    /// The finished tickets the host no longer reads, any of which may have an open pull request.
    private var notChecked: Int {
        tickets.count { !$0.isOpen && $0.pullRequest?.state != .merged && $0.pullRequest?.state != .open }
    }

    /// How many finished tickets of the open projects the snapshot leaves out; nil when that can't
    /// be told. The host counts those each coordinator owns, and lists only coordinators with any.
    private var notRead: Int? {
        guard let owned = snapshot.ticketsOwned else { return nil }
        var count = 0
        for coordinator in coordinators.keys {
            let listed = tickets.count { $0.coordinatorID == coordinator }
            let left = (owned[coordinator] ?? 0) - listed
            guard left >= 0 else { return nil }
            count += left
        }
        return count
    }

    /// Whether no finished ticket's pull request can be missing for not being read.
    private var readsAll: Bool { notRead == 0 }

    private var onGitHub: [Watched] { watched.filter { $0.freshness != .notOnGitHub } }
    private var offGitHub: [Watched] { watched.filter { $0.freshness == .notOnGitHub } }
    private var allWorked: Bool { onGitHub.allSatisfy(\.freshness.hasWorked) }

    /// The oldest check of the rows' and the open tickets' repositories, only when each is known
    /// and has one. Others may be watched too, for finished tickets the snapshot leaves out.
    private var oldestCheck: Date? {
        guard entries.allSatisfy({ $0.repositoryID != nil }) else { return nil }
        return onGitHub.compactMap { if case .worked(let date) = $0.freshness { date } else { nil } }.min()
    }

    /// Whether something that could hold a row is known not to be known.
    private var isIncomplete: Bool { !readsAll || !allWorked || !maybeProtected.isEmpty || !offGitHub.isEmpty }

    // MARK: - The blocks

    var home: HumanMergeList.HomeRow? {
        if entries.isEmpty {
            return isIncomplete || !input.isConnected
                ? .init(title: "\(HumanMergeList.title): not known", detail: "Some may be waiting") : nil
        }
        let count = readsAll ? "\(entries.count)" : "At least \(entries.count)"
        return .init(title: "\(count) only you can merge", detail: "Not known which are ready or how current")
    }

    var blocks: [Block] {
        let problems = entries.filter(\.row.hasProblem)
        var blocks = [Block.heading(HumanMergeList.title, note: headingNote)]
        if input.isConnected {
            blocks += connectedBlocks
        } else {
            blocks += entries.filter { !$0.row.hasProblem }.map { .row($0.row) }
            if entries.isEmpty { blocks.append(.line(.question, noneSaved)) }
        }
        if !problems.isEmpty {
            blocks.append(.heading("Don't merge yet", note: count(of: problems)))
            blocks += problems.map { .row($0.row) }
        }
        blocks += offGitHub.map { .note("\($0.name) · not on GitHub, so never checked") }
        blocks += maybeProtectedNotes
        blocks += [notReadLine, notCheckedLine].compactMap(\.self).map { .line(.question, $0) }
        blocks.append(.foot(
            "Pull requests of Wiffletree's tickets only. Ones you or others opened by hand, and those of closed projects, are not listed."
        ))
        return blocks
    }

    /// Each heading counts its own rows. When all are under "Don't merge yet" it says nothing:
    /// some are saved, and 0 would say that nothing waits.
    private var headingNote: String? {
        if !input.isConnected, let asOf = input.asOf { return "as of \(input.time(asOf))" }
        if entries.isEmpty { return isIncomplete ? "not known" : "none saved" }
        if !allWorked { return "last known" }
        let unsaid = entries.filter { !$0.row.hasProblem }
        return unsaid.isEmpty ? nil : count(of: unsaid)
    }

    private func count(of entries: [Entry]) -> String {
        readsAll ? "\(entries.count)" : "at least \(entries.count)"
    }

    private var connectedBlocks: [Block] {
        let unsaid = entries.filter { !$0.row.hasProblem }
        guard allWorked else { return staleBlocks }
        if entries.isEmpty { return [.line(.question, noneSaved)] }
        var blocks: [Block] = []
        if !unsaid.isEmpty { blocks.append(.note("Wiffletree doesn't know which of these are ready. Ask before you merge.")) }
        blocks.append(.line(.clock, "\(oldestCheckSentence("these repositories"))When each row was read is unknown."))
        return blocks + unsaid.map { .row($0.row) }
    }

    /// Some repository's rows are known to be old: each such repository says why, over its rows.
    private var staleBlocks: [Block] {
        var blocks: [Block] = []
        for repository in onGitHub {
            guard let box = box(for: repository) else { continue }
            blocks.append(box)
            blocks += unsaidRows(of: repository)
        }
        for repository in onGitHub where repository.freshness.hasWorked {
            if repository.entries.isEmpty {
                blocks.append(.note("\(repository.name) · none saved, which doesn't mean none are waiting"))
            } else {
                blocks.append(.line(.clock, "\(repository.name) · as last saved on the Mac; when is unknown"))
                blocks += unsaidRows(of: repository)
            }
        }
        blocks += offGitHub.flatMap(unsaidRows)
        blocks += entries.filter { $0.repositoryID == nil && !$0.row.hasProblem }.map { .row($0.row) }
        return blocks
    }

    private func unsaidRows(of repository: Watched) -> [Block] {
        repository.entries.filter { !$0.row.hasProblem }.map { .row($0.row) }
    }

    private func box(for repository: Watched) -> Block? {
        let name = repository.name
        let host = input.hostName
        let missing = "Pull requests may be missing or already merged."
        switch repository.freshness {
        case .worked, .notOnGitHub:
            return nil
        case .failed(let last, let next, let error):
            let again = next.map { "tries again at \(input.time($0))" }
            let worked = last.map { "It last worked at \(input.time($0)) (\(HumanMergeList.age(of: $0, at: input.now)))" }
            let sentence = switch (worked, again) {
            case (let worked?, let again?): " \(worked) and \(again)."
            case (let worked?, nil): " \(worked)."
            case (nil, let again?): " When it last worked isn't known. It \(again)."
            case (nil, nil): " When it last worked isn't known."
            }
            return .box(
                .warning, title: "Can't check \(name) on GitHub",
                text: "\(host)'s last check failed.\(sentence) Its answer: “\(error.trimmingCharacters(in: .whitespacesAndNewlines))”. \(missing)"
            )
        case .old(let since):
            return .box(
                .warning, title: "\(name) not checked since \(input.time(since))",
                text: "\(host) last read it on GitHub \(HumanMergeList.age(of: since, at: input.now)). \(missing)"
            )
        case .notChecked:
            return .box(
                .clock, title: "Not checked yet",
                text: "\(host) hasn't read \(name)'s pull requests since it started. Some may be waiting."
            )
        case .clockAhead:
            return .box(
                .clock, title: "Not known when \(name) was checked",
                text: "\(host)'s clock is ahead of this iPhone's. \(missing)"
            )
        case .notSaid:
            return .box(
                .clock, title: "Not known when \(name) was checked",
                text: "\(host) runs a version of Wiffletree that doesn't say. \(missing)"
            )
        }
    }

    private func oldestCheckSentence(_ repositories: String) -> String {
        oldestCheck.map { "Oldest check of \(repositories): \(HumanMergeList.age(of: $0, at: input.now)). " } ?? ""
    }

    /// With none saved, the finished tickets not checked are named here rather than under the list.
    /// While finished tickets aren't read, what the host has saved isn't known.
    private var noneSaved: String {
        let check = input.isConnected ? oldestCheckSentence("the open tickets' repositories") : ""
        guard readsAll else {
            return "\(check)\(input.hostName) names no open pull request into a protected branch here. Some may be waiting."
        }
        let saved = "\(input.hostName) has saved no open pull request into a protected branch. It can't tell yet whether it missed one"
        guard notChecked > 0 else { return "\(check)\(saved)." }
        return "\(check)\(saved), and no longer checks \(notChecked == 1 ? "1 finished ticket" : "\(notChecked) finished tickets")."
    }

    /// What the host's list leaves out: every finished ticket whose latest review didn't pass,
    /// though it was waived or published with the human's approval, or whose pull request the host
    /// no longer reads, or opens into a branch it doesn't know to be protected.
    private var notReadLine: String? {
        guard let notRead else {
            return "How many finished tickets aren't read here isn't known. One may have an open pull request."
        }
        if notRead == 0 { return nil }
        let subject = notRead == 1 ? "1 finished ticket isn't read here." : "\(notRead) finished tickets aren't read here."
        return snapshot.meFacts == nil
            ? "\(subject) \(notRead == 1 ? "It" : "Any of them") may have an open pull request."
            : "\(subject) One with a waived review, or one whose pull request isn't checked any more, may have an open pull request."
    }

    private var notCheckedLine: String? {
        let namesThem = readsAll && entries.isEmpty && (allWorked || !input.isConnected)
        guard notChecked > 0, !namesThem else { return nil }
        return notChecked == 1
            ? "Not checked: 1 finished ticket whose pull request was closed or never seen. It may be open."
            : "Not checked: \(notChecked) finished tickets whose pull request was closed or never seen. One may be open."
    }

    /// Pull requests left out because their base may or may not be protected.
    private var maybeProtectedNotes: [Block] {
        maybeProtected.sorted { $0.value[0].number < $1.value[0].number }.map { id, pullRequests in
            let name = repository(id)?.name ?? "A repository"
            let list = pullRequests.map { "#\($0.number) into \($0.base)" }.joined(separator: ", ")
            return .line(
                .question,
                "\(name) · \(list): \(input.hostName) couldn't read which branches are protected, so only you may be able to merge \(pullRequests.count == 1 ? "it" : "them")."
            )
        }
    }
}
