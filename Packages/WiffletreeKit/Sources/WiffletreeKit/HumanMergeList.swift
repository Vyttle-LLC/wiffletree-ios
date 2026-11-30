import Foundation

/// The Inbox's pull requests that only the human can merge, across a host's open projects. From a
/// host that sends its answers they are those it answers ready, "Ready to merge". From an older
/// one they are those that pass everything this iPhone knows, "Only you can merge", which it never
/// calls ready. It never says that none waits. The rules are in `design/pull-requests.md`.
public struct HumanMergeList: Equatable, Sendable {
    /// What the list is worked out from.
    public struct Input: Sendable {
        /// The host's snapshot without closed projects; nil until the first one arrives.
        public var snapshot: Snapshot?
        /// When the snapshot was asked for.
        public var asOf: Date?
        public var hostName: String
        public var isConnected: Bool
        /// Whether the snapshot was asked for on this connection. None is ready from an earlier one.
        public var hasAnswered: Bool
        /// The connection stopped for good, which the Inbox's banner says as "Not connected"
        /// before the first snapshot.
        public var isStopped: Bool
        /// Whether the host lets this iPhone send messages.
        public var hasControl: Bool
        public var now: Date
        /// Writes a time out, such as "9:24".
        public var time: @Sendable (Date) -> String

        public init(
            snapshot: Snapshot?, asOf: Date?, hostName: String, isConnected: Bool, hasAnswered: Bool = true,
            isStopped: Bool = false, hasControl: Bool,
            now: Date, time: @escaping @Sendable (Date) -> String
        ) {
            self.snapshot = snapshot
            self.asOf = asOf
            self.hostName = hostName
            self.isConnected = isConnected
            self.hasAnswered = hasAnswered
            self.isStopped = isStopped
            self.hasControl = hasControl
            self.now = now
            self.time = time
        }
    }

    /// A pull request's row.
    public struct Row: Equatable, Identifiable, Sendable {
        /// The ticket's id.
        public let id: String
        public let projectID: String
        public let number: Int
        public let title: String
        /// Such as "Tide alerts · tidepool #221 into main".
        public let place: String
        public let facts: String
        public var tone = Tone.plain
        /// The coordinator's word, such as "Coordinator said ready at 9:20".
        public var said: String?
        /// Its page on github.com; nil when the saved address is anything else.
        public let url: URL?
        public let canAsk: Bool
        /// What Ask coordinator puts in the project's chat, unsent.
        public let question: String

        public enum Tone: Sendable {
            case plain
            /// The host answers ready, and the review passed.
            case good
            /// The host answers ready, though the review left something open.
            case caution
        }
    }

    /// A part of what the sheet under the list says.
    public struct Section: Equatable, Sendable {
        public let title: String
        /// Plain text, some of it from outside, such as a failed check's error.
        public let lines: [String]
    }

    /// Over the rows.
    public let title: String
    /// The host says which are ready.
    public let isAnswered: Bool
    public static let leftOutTitle = "What this list leaves out"

    public let rows: [Row]
    /// The list's own line in the Inbox: what can't be checked, else that there's none to show.
    /// Nil when rows show and all was checked, and while the "Not connected" notice says it.
    public let note: String?
    /// Home's quiet row: how many rows there are, else what can't be checked; nil for neither.
    /// Ready ones are in its Need you card instead.
    public let home: String?
    public let leftOut: [Section]

    public init(_ input: Input) {
        guard let snapshot = input.snapshot else {
            let line = Self.notKnown(input)
            rows = []
            title = Self.unansweredTitle
            isAnswered = false
            note = input.isStopped ? nil : line
            home = line
            // An empty snapshot gives the sheet's words with no count or name.
            leftOut = [
                Self.notCheckedNow([Self.notAnswered(input)]), Self.shown(on: input.hostName),
                Builder(input, Snapshot(projects: [], sessions: [], attention: [], tickets: [])).leftOutSection,
            ]
            return
        }
        let builder = Builder(input, snapshot)
        isAnswered = snapshot.pullRequestAnswers != nil
        title = isAnswered ? "Ready to merge" : Self.unansweredTitle
        let waits = isAnswered && input.isConnected && !input.hasAnswered
        let rows = input.isConnected && !waits ? builder.rows : []
        let unchecked = waits ? Self.notKnown(input) : input.isConnected ? builder.uncheckedLine : nil
        self.rows = rows
        note = input.isConnected ? unchecked ?? (rows.isEmpty ? "No pull request to show." : nil) : nil
        home = rows.isEmpty || isAnswered
            ? (input.isConnected ? unchecked : "Pull requests not checked: not connected.")
            : "\(rows.count) only you can merge"
        let reasons = waits ? [Self.notAnswered(input)] : input.isConnected
            ? builder.uncheckedReasons : ["This iPhone isn't connected to \(input.hostName), so none are shown."]
        leftOut = (reasons.isEmpty ? [] : [Self.notCheckedNow(reasons)])
            + [isAnswered ? Self.shownAsReady(by: input.hostName) : Self.shown(on: input.hostName), builder.leftOutSection]
    }

    private static let unansweredTitle = "Only you can merge"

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

    private static func notKnown(_ input: Input) -> String { "Pull requests not known until \(input.hostName) answers." }

    private static func notAnswered(_ input: Input) -> String { "\(input.hostName) hasn't answered yet, so none are shown." }

    private static func notCheckedNow(_ reasons: [String]) -> Section {
        Section(title: "Not checked now", lines: reasons)
    }

    private static func shownAsReady(by hostName: String) -> Section {
        Section(title: "What it shows", lines: [
            "Open pull requests that only you can merge and that \(hostName) says are ready, only when all of the following is true.",
            "Its coordinator said ready for its current commit and base, and nothing has happened since that asks for another look.",
            "Its latest review passed, or ended blocked and was waived or published with your approval. The card says which.",
            "\(hostName) found its checks, conflicts, threads and what it's stacked on in order.",
            "The pull request itself was read from GitHub less than 10 minutes ago.",
            "This iPhone is connected.",
            "A coordinator can be mistaken, and up to 10 minutes of changes may not be known. GitHub's page is the last look before you merge.",
        ])
    }

    private static func shown(on hostName: String) -> Section {
        Section(title: "What it shows", lines: [
            "Open pull requests into protected branches, only when all of the following is known.",
            "The ticket's latest review passed. A blocked review doesn't count, even a waived one.",
            "The checks passed. No checks, running checks and failed checks don't count.",
            "It isn't a draft or in the merge queue, has no unresolved thread, and GitHub says it merges cleanly.",
            "The PR keeper reports no unreviewed commits and no try running, and nothing it's stacked on is still open.",
            "Its ticket isn't assigned, being verified or failed.",
            "\(hostName)'s last check of its repository worked, no more than 10 minutes ago.",
            "This iPhone is connected.",
            "One shown here may still have commits no review checked, as this iPhone doesn't compare it with the reviewed commit. One whose card says “with a waiver” does.",
            "One its coordinator is holding can still show, because \(hostName) doesn't send that yet.",
            "\(hostName) says when it checked a repository, not when it read each pull request. One shown here may have changed or merged.",
        ])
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
    /// How far ahead of this iPhone's clock a check still counts as just now.
    static let clockTolerance: TimeInterval = 60

    init(of repositoryID: String, in snapshot: Snapshot, at now: Date) {
        guard let checks = snapshot.pullRequestChecks else { self = .notSaid; return }
        guard let check = checks.first(where: { $0.repositoryID == repositoryID }) else { self = .notChecked; return }
        let checkedAt = check.checkedAt.map(Date.init(milliseconds:)).map { date in
            date.timeIntervalSince(now) <= Self.clockTolerance ? min(date, now) : date
        }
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

    /// When a check last worked, as far as it can be told.
    var lastWorked: Date? {
        switch self {
        case .worked(let date), .old(let date): date
        case .failed(let last, _, _): last
        case .notChecked, .clockAhead, .notSaid, .notOnGitHub: nil
        }
    }
}

extension Date {
    init(milliseconds: Int64) {
        self.init(timeIntervalSince1970: TimeInterval(milliseconds) / 1000)
    }
}

/// Works the list out from one snapshot, which leaves most finished tickets out. The host's
/// archive has them, but it is too large to read here.
private struct Builder {
    /// A repository the host checks now for the tickets this iPhone knows.
    private struct Watched {
        let id: String
        /// Nil when the snapshot doesn't list it.
        let name: String?
        let freshness: RepositoryFreshness
    }

    /// An open pull request of a ticket in the snapshot.
    private struct Open {
        let project: Project
        let ticket: Ticket
        let pullRequest: PullRequest
        let repository: Repository?
        let isProtected: Bool
    }

    private let input: HumanMergeList.Input
    private let snapshot: Snapshot
    /// By id, the coordinators of the open projects, archived ones too.
    private let coordinators: [String: Session]
    /// The snapshot's tickets of the open projects.
    private let tickets: [Ticket]
    private let ticketsByID: [String: Ticket]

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
    }

    // MARK: - Which pull requests

    private var openPullRequests: [Open] {
        // The host's own list says a base is protected even when this iPhone can't tell.
        let onHostsList = Set(snapshot.projects.flatMap { snapshot.meFacts?[$0.id]?.merges ?? [] }.map(\.ticketID))
        return snapshot.projects.flatMap { project in
            tickets.filter { coordinators[$0.coordinatorID]?.projectID == project.id }.compactMap { ticket in
                guard let pullRequest = ticket.pullRequest, pullRequest.state == .open else { return nil }
                let repository = repository(ticket.repositoryID)
                return Open(
                    project: project, ticket: ticket, pullRequest: pullRequest, repository: repository,
                    isProtected: onHostsList.contains(ticket.id) || repository?.protects(pullRequest.base) == true
                )
            }
        }
    }

    var rows: [HumanMergeList.Row] {
        if snapshot.pullRequestAnswers == nil { return openPullRequests.filter(passes).map(row) }
        return ReadyPullRequests(in: snapshot, isConnected: input.isConnected, at: input.now).answers.map(row)
    }

    private func row(_ answer: PullRequestAnswer) -> HumanMergeList.Row {
        let project = snapshot.projects.first { $0.id == answer.projectID }?.name ?? "Project"
        let url = answer.githubURL
        let review = answer.reviewWords
        return HumanMergeList.Row(
            id: answer.ticketID, projectID: answer.projectID, number: answer.number, title: answer.plainTitle,
            place: "\(project) · \(answer.name) into \(answer.base.plainLine.isolated)",
            facts: url == nil ? "\(review) It has no GitHub address yet, so it can't be opened here." : review,
            tone: answer.reviewPassed ? .good : .caution, said: answer.saidWords(at: input.now, time: input.time),
            url: url, canAsk: false, question: ""
        )
    }

    private func passes(_ open: Open) -> Bool {
        open.isProtected && isWatched(open.ticket) && freshness(open.ticket.repositoryID).hasWorked
            && open.ticket.nothingSpeaksAgainstMerging(
                open.pullRequest, stackParent: open.ticket.stackedOn.flatMap { ticketsByID[$0] }
            )
    }

    private func row(_ open: Open) -> HumanMergeList.Row {
        let number = open.pullRequest.number
        let name = open.repository.map { "\($0.name) #\(number)" } ?? "#\(number)"
        let url = open.pullRequest.githubURL
        // A passed review with a waiver left commits unchecked, which the row mustn't hide.
        let review = open.ticket.waiver == nil ? "Review passed" : "Review passed with a waiver"
        let facts = "\(review), checks passed."
        return HumanMergeList.Row(
            id: open.ticket.id, projectID: open.project.id, number: number, title: open.ticket.title,
            place: "\(open.project.name) · \(name) into \(open.pullRequest.base)",
            facts: url == nil ? "\(facts) Its saved address isn't a GitHub pull request, so it can't be opened here." : facts,
            url: url, canAsk: input.hasControl, question: "Is \(name) ready for me to merge?"
        )
    }

    // MARK: - What is checked

    /// The host reads a ticket's pull request while its coordinator isn't archived and it is open,
    /// or finished with its saved pull request open.
    private func isWatched(_ ticket: Ticket) -> Bool {
        guard let coordinator = coordinators[ticket.coordinatorID], !coordinator.archived else { return false }
        return ticket.isOpen || ticket.pullRequest?.state == .open
    }

    /// The repositories on GitHub watched now. The host keeps the old check of one it stopped
    /// watching, which says nothing.
    private var watchedOnGitHub: [Watched] {
        var seen: Set<String> = []
        let ofAnswers = (snapshot.pullRequestAnswers ?? []).compactMap { repository(of: $0)?.id }
        return (tickets.filter(isWatched).compactMap(\.repositoryID) + ofAnswers).filter { seen.insert($0).inserted }
            .map { Watched(id: $0, name: repository($0)?.name, freshness: freshness($0)) }
            .filter { $0.freshness != .notOnGitHub }
    }

    /// An answer that can't be used though its repository's check works: its own pull request was
    /// not read lately, or the host couldn't work the answer out.
    private struct Unread {
        let name: String
        let read: PullRequestAnswer.Read
    }

    private var unread: [Unread] {
        let unchecked = Set(watchedOnGitHub.filter { !$0.freshness.hasWorked }.map(\.id))
        return (snapshot.pullRequestAnswers ?? []).compactMap { answer in
            let read = answer.read(at: input.now)
            let repository = repository(of: answer)
            guard answer.isUnknown(read), repository.map({ !unchecked.contains($0.id) }) ?? true else { return nil }
            return Unread(name: repository?.name ?? answer.repositoryName ?? "a repository", read: read)
        }
    }

    private func repository(of answer: PullRequestAnswer) -> Repository? {
        if let ticket = ticketsByID[answer.ticketID] { return repository(ticket.repositoryID) }
        return snapshot.repositories.first { $0.fullName != nil && $0.fullName == answer.repository }
    }

    /// One line for all the repositories that can't be checked, naming one only when it is the
    /// only one of several, since the oldest of their checks that worked when each has one.
    var uncheckedLine: String? {
        let watched = watchedOnGitHub
        let unchecked = watched.filter { !$0.freshness.hasWorked }
        let unread = unread
        guard !unchecked.isEmpty || !unread.isEmpty else { return nil }
        let subject = if unchecked.count == watched.count, !watched.isEmpty {
            "Pull requests"
        } else if unread.isEmpty, unchecked.count == 1, let name = unchecked[0].name {
            "Pull requests in \(name)"
        } else {
            "Some pull requests"
        }
        let checks = unchecked.compactMap(\.freshness.lastWorked) + unread.compactMap(\.read.lastKnown)
        let since = checks.count == unchecked.count + unread.count ? checks.min().map { " since \(input.time($0))" } ?? "" : ""
        return "\(subject) not checked\(since)."
    }

    var uncheckedReasons: [String] {
        var seen: Set<String> = []
        return watchedOnGitHub.flatMap(reasons) + unread.map(reason).filter { seen.insert($0).inserted }
    }

    /// Why an answer can't be used, without naming its pull request.
    private func reason(_ unread: Unread) -> String {
        let host = input.hostName
        return switch unread.read {
        case .old(let since):
            "\(host) last read a pull request in \(unread.name) at \(input.time(since)) (\(HumanMergeList.age(of: since, at: input.now)))."
        case .clockAhead:
            "\(host)'s clock is ahead of this iPhone's, so when it read a pull request in \(unread.name) isn't known."
        case .unknown:
            "\(host) doesn't know when it read a pull request in \(unread.name)."
        case .fresh:
            "\(host) couldn't work out its answer for a pull request in \(unread.name)."
        }
    }

    private func reasons(_ repository: Watched) -> [String] {
        let name = repository.name ?? "a repository"
        let host = input.hostName
        switch repository.freshness {
        case .worked, .notOnGitHub:
            return []
        case .failed(let last, let next, let error):
            let lines: [String?] = [
                "\(host)'s last check of \(name) failed.",
                last.map { "It last worked at \(input.time($0)) (\(HumanMergeList.age(of: $0, at: input.now)))." },
                next.map { "It tries again at \(input.time($0))." },
                "The check's answer: “\(error.trimmingCharacters(in: .whitespacesAndNewlines))”",
            ]
            return lines.compactMap(\.self)
        case .old(let since):
            return ["\(host) last checked \(name) at \(input.time(since)) (\(HumanMergeList.age(of: since, at: input.now)))."]
        case .notChecked:
            return ["\(host) hasn't checked \(name) since it started."]
        case .clockAhead:
            return ["\(host)'s clock is ahead of this iPhone's, so when it checked \(name) isn't known."]
        case .notSaid:
            return ["\(host) runs a version of Wiffletree that doesn't say when it checked \(name)."]
        }
    }

    private func repository(_ id: String?) -> Repository? {
        snapshot.repositories.first { $0.id == id }
    }

    private func freshness(_ repositoryID: String?) -> RepositoryFreshness {
        RepositoryFreshness(of: repositoryID ?? "", in: snapshot, at: input.now)
    }

    // MARK: - What is left out

    var leftOutSection: HumanMergeList.Section {
        if snapshot.pullRequestAnswers != nil { return answeredLeftOutSection }
        return HumanMergeList.Section(title: "Left out, though some may be open", lines: [
            "Pull requests that don't pass all of the above. Their projects' tickets still show them.",
            notReadLine,
            notCheckedLine,
            notOnGitHubLine,
            protectionUnknownLine,
            earlierCoordinatorLine,
            "Pull requests that no Wiffletree ticket made, such as ones opened by hand.",
            "Pull requests of closed projects.",
        ].compactMap(\.self))
    }

    private var answeredLeftOutSection: HumanMergeList.Section {
        HumanMergeList.Section(title: "Left out, though some may be open", lines: [
            "Pull requests that \(input.hostName) doesn't say are ready. Their projects' tickets still show them.",
            unwatchedLine,
            notOnGitHubLine,
            "A second open pull request on one branch.",
            "Pull requests that no Wiffletree ticket made, such as ones opened by hand.",
            "Pull requests of closed projects.",
        ].compactMap(\.self))
    }

    /// The finished tickets the host says it no longer checks, which it counts itself.
    private var unwatchedLine: String? {
        let subject = "\(input.hostName) no longer checks"
        return switch snapshot.pullRequestsUnwatched?.values.reduce(0, { $0.addingReportingOverflow($1).partialValue }) {
        case nil: "How many finished tickets \(input.hostName) no longer checks isn't known. One may have an open pull request."
        case 0: nil
        case 1: "\(subject) 1 finished ticket. It may have an open pull request."
        case let count?: "\(subject) \(count) finished tickets. One may have an open pull request."
        }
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

    private var notReadLine: String? {
        switch notRead {
        case nil: "How many finished tickets this iPhone doesn't read isn't known. One may have an open pull request."
        case 0: nil
        case 1: "This iPhone doesn't read 1 finished ticket. It may have an open pull request."
        case let count?: "This iPhone doesn't read \(count) finished tickets. One may have an open pull request."
        }
    }

    /// The finished tickets in the snapshot whose pull request the host no longer reads.
    private var notCheckedLine: String? {
        let count = tickets.count { !$0.isOpen && $0.pullRequest?.state != .merged && $0.pullRequest?.state != .open }
        let subject = "\(input.hostName) no longer checks"
        return switch count {
        case 0: nil
        case 1: "\(subject) 1 finished ticket whose pull request was closed or never seen. It may be open."
        default: "\(subject) \(count) finished tickets whose pull request was closed or never seen. One may be open."
        }
    }

    private var notOnGitHubLine: String {
        var seen: Set<String> = []
        let names = tickets.filter(isWatched).compactMap(\.repositoryID)
            .filter { seen.insert($0).inserted && freshness($0) == .notOnGitHub }
            .compactMap { repository($0)?.name }
        return switch names.count {
        case 0: "Pull requests in repositories that aren't on GitHub, which are never checked."
        case 1: "\(names[0]) isn't on GitHub, so it's never checked."
        default: "\(names.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))) aren't on GitHub, so they're never checked."
        }
    }

    /// A base may be protected unknown to this iPhone until the host has read the repository's
    /// branches.
    private var protectionUnknownLine: String {
        var seen: Set<String> = []
        let names = openPullRequests.filter { !$0.isProtected && $0.repository?.hasReadProtection != true }
            .map { $0.repository?.name ?? "a repository" }
            .filter { seen.insert($0).inserted }
        guard !names.isEmpty else {
            return "Pull requests into a branch that may be protected, when \(input.hostName) couldn't read which branches are."
        }
        let list = names.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        return "\(input.hostName) couldn't read which branches are protected in \(list). Some open pull requests there aren't shown."
    }

    private var earlierCoordinatorLine: String? {
        tickets.contains { $0.pullRequest?.state == .open && !isWatched($0) }
            ? "Open pull requests of a coordinator you archived, which \(input.hostName) no longer checks."
            : nil
    }
}
