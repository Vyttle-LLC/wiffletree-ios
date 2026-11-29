import Foundation
import Testing
@testable import WiffletreeKit

/// A workspace as the host's JSON has it, decoded as the app decodes it.
private struct World {
    /// 9:41, in seconds since the epoch, in the zone the tests write times in.
    static let now = Date(timeIntervalSince1970: 9 * 3600 + 41 * 60)

    var projects = [("p1", "Tide alerts"), ("p2", "Station map")]
    var archivedCoordinators: Set<String> = []
    /// An archived coordinator of p1, which the snapshot lists beside its open one.
    var earlierCoordinator: String?
    var tickets: [[String: Any]] = []
    /// By coordinator, the finished tickets the snapshot leaves out.
    var left: [String: Int] = [:]
    var countsTickets = true
    var repositories: [[String: Any]] = [World.repository("tidepool"), World.repository("shoreline")]
    var checks: [[String: Any]]? = [World.check("tidepool", minutesAgo: 1), World.check("shoreline", minutesAgo: 0)]
    var merges: [String: [[String: Any]]]? = [:]
    var isConnected = true
    var hasControl = true
    var now = World.now
    var asOf = World.now

    static func milliseconds(_ date: Date) -> Int { Int(date.timeIntervalSince1970 * 1000) }

    static func repository(_ name: String, readsProtection: Bool = true, entries: [String] = []) -> [String: Any] {
        let branches: [String: Any] = readsProtection
            ? ["default_branch": "main", "rulesets": [], "protection_rules": ["release/*"]] : [:]
        return [
            "id": name, "name": name, "base": "origin/main", "protected_branches": entries,
            "github": ["owner": "o", "name": name, "facts": ["branches": branches]],
        ]
    }

    static func check(
        _ repository: String, minutesAgo: Double?, error: String? = nil, watched: Bool = true, nextIn minutes: Double = 1
    ) -> [String: Any] {
        [
            "repository_id": repository,
            "checked_at": minutesAgo.map { milliseconds(now.addingTimeInterval(-$0 * 60)) as Any } ?? NSNull(),
            "error": error ?? NSNull(), "watched": watched, "next_at": milliseconds(now.addingTimeInterval(minutes * 60)),
        ]
    }

    static func cycle(_ outcome: String, cycle: Int = 1) -> [String: Any] {
        ["cycle": cycle, "max_rounds": 3, "outcome": outcome, "rounds": [["round": 1, "commit": "abc", "verifiers": []]]]
    }

    static func ticket(
        _ number: Int?, _ title: String = "Show thresholds on the station page", repository: String = "tidepool",
        coordinator: String = "c1", state: String = "passed", review: String? = "passed", prState: String = "open",
        pr: [String: Any] = [:], ticket: [String: Any] = [:]
    ) -> [String: Any] {
        var json: [String: Any] = [
            "id": "t\(number ?? 0)", "coordinator_id": coordinator, "repository_id": repository, "title": title, "brief": "…",
            "branch": "b", "state": state,
        ]
        if let review { json["verification"] = cycle(review) }
        if let number {
            json["pull_request"] = [
                "number": number, "url": "https://github.com/o/\(repository)/pull/\(number)", "state": prState, "draft": false,
                "base": "main", "head": "abc", "merge_state": "clean", "checks": "success", "unresolved_threads": 0,
                "comments": [:], "in_merge_queue": false,
            ].merging(pr) { $1 }
        }
        return json.merging(ticket) { $1 }
    }

    /// Nil stands for a host that gave no snapshot yet.
    func input(snapshot isKnown: Bool = true) throws -> HumanMergeList.Input {
        let sessions = projects.enumerated().map { index, project in
            coordinator("c\(index + 1)", project.0)
        }
        var json: [String: Any] = [
            "projects": projects.map { ["id": $0.0, "name": $0.1] },
            "sessions": sessions.filter { !archivedCoordinators.contains($0["id"] as! String) }
                + [earlierCoordinator].compactMap(\.self).map { coordinator($0, "p1").merging(["archived": true]) { $1 } },
            "attention": [], "tickets": tickets, "repositories": repositories,
        ]
        json["pull_request_checks"] = checks
        json["me_facts"] = merges?.mapValues { ["ready_to_close": false, "merges": $0] }
        if countsTickets {
            json["tickets_owned"] = Dictionary(tickets.map { ($0["coordinator_id"] as! String, 1) }, uniquingKeysWith: +)
                .merging(left, uniquingKeysWith: +)
        }
        let snapshot = try decode(Snapshot.self, json)
        return HumanMergeList.Input(
            snapshot: isKnown ? snapshot.withoutClosedProjects() : nil, asOf: isKnown ? asOf : nil,
            hostName: "Studio Mac", isConnected: isConnected, hasControl: hasControl, now: now,
            time: { date in
                let minutes = Int(date.timeIntervalSince1970 / 60)
                return "\(minutes / 60):\(String(format: "%02d", minutes % 60))"
            }
        )
    }

    func list() throws -> HumanMergeList { HumanMergeList(try input()) }

    func row() throws -> HumanMergeList.Row {
        let rows = try list().rows
        #expect(rows.count == 1)
        return try #require(rows.first)
    }

    private func coordinator(_ id: String, _ project: String) -> [String: Any] {
        ["id": id, "project_id": project, "name": id, "role": "project_orchestrator", "provider": "claude", "status": "ready"]
    }

    private func decode<T: Decodable>(_ type: T.Type, _ json: [String: Any]) throws -> T {
        try HostJSON.decoder.decode(type, from: JSONSerialization.data(withJSONObject: json))
    }
}

private extension HumanMergeList {
    /// Every word the list shows.
    var text: String {
        blocks.map { block in
            switch block {
            case .heading(let title, let note): "\(title) [\(note ?? "")]"
            case .note(let text), .line(_, let text), .foot(let text): text
            case .box(_, let title, let text): "\(title): \(text)"
            case .row(let row): "\(row.title) | \(row.place) | \(row.facts)"
            }
        }.joined(separator: "\n")
    }

    /// Everything under "Don't merge yet".
    var notYet: [Row] {
        guard let index = blocks.firstIndex(where: { if case .heading("Don't merge yet", _) = $0 { true } else { false } }) else { return [] }
        return blocks[index...].compactMap { if case .row(let row) = $0 { row } else { nil } }
    }

    var headingNotes: [String?] {
        blocks.flatMap { if case .heading(_, let note) = $0 { [note] } else { [] as [String?] } }
    }

    var boxes: [String] {
        blocks.compactMap { if case .box(_, let title, let text) = $0 { "\(title): \(text)" } else { nil } }
    }
}

struct HumanMergeListRowTests {
    @Test func aPullRequestWithNoKnownProblemIsNotSaid() throws {
        let world = World(tickets: [World.ticket(221)])
        let row = try world.row()
        #expect(row.title == "Show thresholds on the station page")
        #expect(row.place == "Tide alerts · tidepool #221 into main")
        #expect(row.facts == "Review passed, checks passed. Not said whether it's ready.")
        #expect(row.glyph == .question)
        #expect(!row.hasProblem && !row.isStale && row.canAsk)
        #expect(row.githubTitle == "GitHub")
        #expect(row.url?.absoluteString == "https://github.com/o/tidepool/pull/221")
        #expect(row.question == "Is tidepool #221 ready for me to merge?")
        #expect(row.projectID == "p1")
    }

    @Test func pullRequestsWithOneNumberAreAskedAboutApart() throws {
        var world = World(tickets: [World.ticket(12), World.ticket(12, repository: "shoreline", ticket: ["id": "other"])], left: ["c1": 1])
        world.merges = ["p1": [["ticket_id": "finished", "number": 12, "base": "main"]]]
        #expect(try world.list().rows.map(\.question) == [
            "Is tidepool #12 ready for me to merge?", "Is shoreline #12 ready for me to merge?", "Is #12 ready for me to merge?",
        ])
    }

    /// The facts table of `pull-requests.md`, with what each row says.
    @Test(arguments: [
        ("assigned", "passed", [:], [:], "Its ticket is still assigned."),
        ("verifying", "passed", [:], [:], "Its ticket is being verified."),
        ("verifying", "running", [:], [:], "Its review is running."),
        ("failed", "passed", [:], [:], "Its ticket failed."),
        ("passed", nil, [:], [:], "Not reviewed."),
        ("passed", "running", [:], [:], "Its review is running."),
        ("blocked", "blocked", [:], [:], "Its review is blocked."),
        ("passed", "abandoned", [:], [:], "Its review's outcome isn't known."),
        ("passed", "passed", ["draft": "true"], [:], "It's a draft."),
        ("passed", "passed", ["checks": "failure"], [:], "Checks failed."),
        ("passed", "passed", ["checks": "pending"], [:], "Checks are running."),
        ("passed", "passed", ["checks": "none"], [:], "No checks have run."),
        ("passed", "passed", ["checks": "neutral"], [:], "Its checks aren't known."),
        ("passed", "passed", ["merge_state": "dirty"], [:], "Conflicts with main."),
        ("passed", "passed", ["merge_state": "blocked"], [:], "Blocked on GitHub."),
        ("passed", "passed", ["merge_state": "behind"], [:], "Behind main."),
        ("passed", "passed", ["merge_state": "unstable"], [:], "Unstable on GitHub."),
        ("passed", "passed", ["merge_state": "unknown"], [:], "Whether it conflicts isn't known."),
        ("passed", "passed", ["unresolved_threads": "1"], [:], "1 unresolved thread."),
        ("passed", "passed", ["unresolved_threads": "3"], [:], "3 unresolved threads."),
        ("passed", "passed", ["in_merge_queue": "true"], [:], "Already in the merge queue."),
        ("passed", "passed", [:], ["keeper": #"{"unreviewed":{"head":"a","commits":2,"cycle":1}}"#], "2 commits not reviewed."),
        ("passed", "passed", [:], ["keeper": #"{"unreviewed":{"head":"a","commits":1,"cycle":1}}"#], "1 commit not reviewed."),
        ("passed", "passed", [:], ["keeper": #"{"tries":[{"problem":"checks","ended":"pushed"},{"problem":"conflict"}]}"#], "A PR keeper try is running."),
        ("passed", "passed", [:], ["stacked_on": #""elsewhere""#], "Whether the ticket it's stacked on is open isn't known."),
    ] as [(String, String?, [String: String], [String: String], String)])
    func eachKnownProblemSaysNotYet(
        state: String, review: String?, pr: [String: String], ticket: [String: String], facts: String
    ) throws {
        let world = World(tickets: [
            World.ticket(90, state: state, review: review, pr: pr.mapValues(Self.value), ticket: ticket.mapValues(Self.value)),
        ])
        let list = try world.list()
        #expect(list.notYet.map(\.facts) == [facts])
        #expect(list.notYet.first?.glyph == .warning)
        #expect(list.headingNotes == [nil, "1"])
        #expect(!list.text.contains("none saved"))
        #expect(!list.text.contains("Not said"))
    }

    /// A JSON value as the table writes it: JSON where it is JSON, else a string.
    private static func value(_ text: String) -> Any {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)) ?? text
    }

    @Test func factsThatSayNothingLeaveItNotSaid() throws {
        let ended: [String: Any] = ["tries": [["problem": "conflict", "ended": ["thrown_away": "no"]]]]
        let row = try World(tickets: [World.ticket(1, pr: ["merge_state": "has_hooks"], ticket: ["keeper": ended])]).row()
        #expect(row.facts == "Review passed, checks passed. Not said whether it's ready.")
    }

    @Test func severalProblemsAllShowConflictsFirst() throws {
        let row = try World(tickets: [
            World.ticket(34, state: "accepted", pr: ["merge_state": "dirty", "checks": "failure", "unresolved_threads": 2]),
        ]).row()
        #expect(row.facts == "Conflicts with main. Checks failed. 2 unresolved threads. Its ticket is accepted.")
    }

    @Test(arguments: [
        (["waiver": "Old tiles flash once"], "Review waived"),
        (["published_cycle": 1], "Review blocked · published with your approval"),
        (["waiver": "Filed for later", "published_cycle": 1], "Review waived"),
    ] as [([String: any Sendable], String)])
    func aBlockedReviewThatWasLetThroughSaysHow(ticket: [String: any Sendable], words: String) throws {
        let row = try World(tickets: [World.ticket(88, state: "blocked", review: "blocked", ticket: ticket)]).row()
        #expect(row.facts == "\(words), checks passed. Not said whether it's ready.")
    }

    @Test func approvingAnEarlierCycleLetsNothingThrough() throws {
        let row = try World(tickets: [
            World.ticket(88, state: "blocked", review: nil, ticket: ["verification": World.cycle("blocked", cycle: 2), "published_cycle": 1]),
        ]).row()
        #expect(row.facts == "Its review is blocked.")
    }

    @Test func aPassedReviewWithWaivedCommitsSaysSo() throws {
        let row = try World(tickets: [World.ticket(88, ticket: ["waiver": "One word"])]).row()
        #expect(row.facts.hasPrefix("Review passed with a waiver, checks passed."))
    }

    @Test(arguments: [
        ("open", true), ("merged", false), ("closed", false),
    ])
    func aStackWaitsForItsParent(parentState: String, waits: Bool) throws {
        let world = World(tickets: [
            World.ticket(320, "Parent", prState: parentState, pr: ["base": "feature/shell"]),
            World.ticket(321, ticket: ["stacked_on": "t320"]),
        ])
        let row = try world.row()
        #expect(row.hasProblem == waits)
        #expect(row.facts.contains("Stacked on #320, which is open.") == waits)
    }

    @Test func aStackOnAnOpenTicketWithoutAPullRequestWaits() throws {
        let world = World(tickets: [
            World.ticket(nil, "Parent", state: "assigned"), World.ticket(321, ticket: ["stacked_on": "t0"]),
        ])
        #expect(try world.row().facts == "Stacked on a ticket that is open.")
    }

    @Test(arguments: [
        ("https://github.com/o/tidepool/pull/221", true),
        ("http://github.com/o/tidepool/pull/221", false),
        ("https://github.com.evil.example/o/tidepool/pull/221", false),
        ("https://github.com@evil.example/o/tidepool/pull/221", false),
        ("https://evil.example/github.com/o/tidepool/pull/221", false),
        ("https://github.com:8443/o/tidepool/pull/221", false),
        ("https://www.github.com/o/tidepool/pull/221", false),
        ("https://github.com/o/tidepool/pull/221/files", false),
        ("https://github.com/o/tidepool/pull/222", false),
        ("https://github.com/login?return_to=https://evil.example/pull/221", false),
        ("javascript:alert(1)", false),
        ("", false),
    ])
    func onlyThePullRequestsOwnGitHubPageOpens(url: String, opens: Bool) throws {
        let row = try World(tickets: [World.ticket(221, pr: ["url": url])]).row()
        #expect((row.url != nil) == opens)
        #expect(row.facts.contains("can't be opened here") != opens)
    }

    @Test func askIsOnlyForAConnectedPhoneWithControl() throws {
        var world = World(tickets: [World.ticket(221), World.ticket(90, pr: ["checks": "failure"])])
        #expect(try world.list().rows.allSatisfy(\.canAsk))
        world.hasControl = false
        #expect(try world.list().rows.allSatisfy { !$0.canAsk })
        world.hasControl = true
        world.isConnected = false
        #expect(try world.list().rows.allSatisfy { !$0.canAsk })
    }
}

struct HumanMergeListMembershipTests {
    @Test(arguments: [
        ("main", true), ("release/1.2", true), ("staging", true), ("feature/shell", false), ("release/1/2", false),
    ])
    func onlyProtectedBasesAreListed(base: String, isListed: Bool) throws {
        let world = World(
            tickets: [World.ticket(221, pr: ["base": base])],
            repositories: [World.repository("tidepool", entries: ["staging"])]
        )
        let list = try world.list()
        #expect(list.rows.map(\.number) == (isListed ? [221] : []))
        #expect(!list.text.contains("couldn't read which branches"))
    }

    @Test(arguments: ["closed", "merged"])
    func endedPullRequestsAreNotListed(state: String) throws {
        #expect(try World(tickets: [World.ticket(221, prState: state)]).list().rows.isEmpty)
    }

    @Test func theListSpansTheOpenProjects() throws {
        let world = World(tickets: [
            World.ticket(88, "Draw stations on the map", repository: "shoreline", coordinator: "c2"), World.ticket(221),
        ])
        #expect(try world.list().rows.map(\.place) == ["Tide alerts · tidepool #221 into main", "Station map · shoreline #88 into main"])
    }

    @Test func closedProjectsAreLeftOut() throws {
        var world = World(
            tickets: [World.ticket(221), World.ticket(nil, state: "closed")], left: ["c1": 9]
        )
        world.merges = ["p1": [["ticket_id": "t222", "number": 222, "base": "main"]]]
        world.archivedCoordinators = ["c1"]
        let list = try world.list()
        #expect(list.rows.isEmpty)
        #expect(!list.text.contains("Not checked") && !list.text.contains("no longer checks"))
        #expect(!list.text.contains("read here"))
    }

    @Test func anAcceptedTicketStillInTheSnapshotShowsItsProblems() throws {
        let world = World(tickets: [World.ticket(34, "Export the log as CSV", state: "accepted", pr: ["merge_state": "dirty"])])
        let row = try world.row()
        #expect(row.title == "Export the log as CSV")
        #expect(row.facts == "Conflicts with main. Its ticket is accepted.")
    }

    @Test func anAcceptedTicketWithoutProblemsIsNotSaid() throws {
        let row = try World(tickets: [World.ticket(34, state: "accepted")]).row()
        #expect(row.facts == "Review passed, checks passed. Not said whether it's ready.")
    }

    @Test func aFinishedTicketsPullRequestShowsItsNumberOnly() throws {
        var world = World(left: ["c1": 1])
        world.merges = ["p1": [["ticket_id": "t221", "number": 221, "base": "main"]]]
        let row = try world.row()
        #expect(row.title == "Pull request #221")
        #expect(row.place == "Tide alerts · #221 into main")
        #expect(row.facts == "Its ticket is finished; only its number is known here. Not said whether it's ready.")
        // The host's list names no repository, so no address can be made for it.
        #expect(row.url == nil)
        #expect(!row.hasProblem && !row.isStale)
        #expect(row.glyph == .question)
        #expect(row.canAsk)
        #expect(row.question == "Is #221 ready for me to merge?")
        #expect(try world.list().headingNotes == ["at least 1"])
        world.hasControl = false
        #expect(try !world.row().canAsk)
        world.hasControl = true
        world.isConnected = false
        #expect(try !world.row().canAsk)
        #expect(try world.row().facts == "Its ticket is finished; only its number is known here. When it was read is unknown.")
        #expect(try world.row().isStale)
    }

    @Test(arguments: [1.0, 17.0])
    func aNumberOnlyRowStaysOutOfDontMergeYet(checkedMinutesAgo: Double) throws {
        var world = World(tickets: [World.ticket(90, pr: ["checks": "failure"])], left: ["c2": 1])
        world.checks = [World.check("tidepool", minutesAgo: checkedMinutesAgo)]
        world.merges = ["p2": [["ticket_id": "t34", "number": 34, "base": "main"]]]
        let list = try world.list()
        #expect(list.rows.map(\.number) == [34, 90])
        #expect(list.notYet.map(\.number) == [90])
    }

    @Test func aTicketInTheSnapshotIsListedOnce() throws {
        var world = World(tickets: [World.ticket(221, state: "accepted")])
        world.merges = ["p1": [["ticket_id": "t221", "number": 221, "base": "main"]]]
        #expect(try world.row().title == "Show thresholds on the station page")
    }

    @Test func theHostsWordThatABaseIsProtectedCounts() throws {
        var world = World(tickets: [World.ticket(221, pr: ["base": "feature/x"])])
        world.merges = ["p1": [["ticket_id": "t221", "number": 221, "base": "feature/x"]]]
        let list = try world.list()
        #expect(list.rows.map(\.number) == [221])
        #expect(list.rows.first?.facts == "Review passed, checks passed. Not said whether it's ready.")
    }

    @Test func aBranchThatMayBeProtectedIsNamedNotDropped() throws {
        let world = World(
            tickets: [World.ticket(320, pr: ["base": "feature/shell"]), World.ticket(321, pr: ["base": "feature/pane"])],
            repositories: [World.repository("tidepool", readsProtection: false)]
        )
        let list = try world.list()
        #expect(list.rows.isEmpty)
        #expect(list.text.contains(
            "tidepool · #320 into feature/shell, #321 into feature/pane: Studio Mac couldn't read which branches are protected, so only you may be able to merge them."
        ))
        #expect(list.headingNotes == ["not known"])
        #expect(list.home?.title == "Only you can merge: not known")
    }

    @Test func theBaseIsKnownToBeProtectedEvenWhenGitHubIsNotRead() throws {
        let world = World(tickets: [World.ticket(221)], repositories: [World.repository("tidepool", readsProtection: false)])
        #expect(try world.row().number == 221)
    }

    @Test func aRepositoryTheHostDoesNotListMayBeProtected() throws {
        let list = try World(tickets: [World.ticket(221)], repositories: []).list()
        #expect(list.rows.isEmpty)
        #expect(list.text.contains("A repository · #221 into main"))
    }
}

struct HumanMergeListFreshnessTests {
    private let one = [World.ticket(221)]
    private let two = [World.ticket(221), World.ticket(88, "Draw stations", repository: "shoreline", coordinator: "c2")]

    @Test func theOldestRepositoryCheckIsTheRepositorysOnly() throws {
        var world = World(tickets: two)
        world.checks = [World.check("tidepool", minutesAgo: 4), World.check("shoreline", minutesAgo: 1)]
        let list = try world.list()
        #expect(list.blocks[0] == .heading("Only you can merge", note: "2"))
        #expect(list.blocks[1] == .note("Wiffletree doesn't know which of these are ready. Ask before you merge."))
        #expect(list.blocks[2] == .line(.clock, "Oldest check of these repositories: 4 min ago. When each row was read is unknown."))
        #expect(list.boxes.isEmpty)
    }

    @Test func aRepositoryNoLongerWatchedSaysNothing() throws {
        var world = World(tickets: one)
        world.checks = [World.check("tidepool", minutesAgo: 1), World.check("shoreline", minutesAgo: 500, error: "gone")]
        let list = try world.list()
        #expect(list.text.contains("Oldest check of these repositories: 1 min ago."))
        #expect(!list.text.contains("shoreline"))
    }

    @Test func theOldestCheckCoversTheRowsAndTheOpenTickets() throws {
        var world = World(tickets: one + [World.ticket(nil, repository: "shoreline", state: "assigned")])
        world.checks = [World.check("tidepool", minutesAgo: 1), World.check("shoreline", minutesAgo: 9)]
        #expect(try world.list().text.contains("Oldest check of these repositories: 9 min ago."))
        world.tickets = one + [World.ticket(88, repository: "shoreline", state: "accepted")]
        #expect(try world.list().text.contains("Oldest check of these repositories: 9 min ago."))
        world.tickets = one + [World.ticket(88, repository: "shoreline", state: "accepted", prState: "merged")]
        #expect(try world.list().text.contains("Oldest check of these repositories: 1 min ago."))
    }

    /// A number-only row's repository isn't known, so neither is its check.
    @Test func noOldestCheckIsShownBesideARowWhoseRepositoryIsNotKnown() throws {
        var world = World(tickets: one, left: ["c1": 1])
        world.merges = ["p1": [["ticket_id": "t9", "number": 9, "base": "main"]]]
        let list = try world.list()
        #expect(!list.text.contains("Oldest check"))
        #expect(list.text.contains("When each row was read is unknown."))
    }

    @Test func aFailedCheckSaysWhenWhyAndWhatIsNext() throws {
        var world = World(tickets: two)
        world.checks = [
            World.check("tidepool", minutesAgo: 17, error: "gh auth login needed", nextIn: 19), World.check("shoreline", minutesAgo: 1),
        ]
        let list = try world.list()
        #expect(list.headingNotes.first == "last known")
        #expect(list.boxes == [
            "Can't check tidepool on GitHub: Studio Mac's last check failed. It last worked at 9:24 (17 min ago) and tries again at 10:00. Its answer: “gh auth login needed”. Pull requests may be missing or already merged.",
        ])
        let rows = list.rows
        #expect(rows.map(\.facts) == [
            "Last saved: open, checks passed. When is unknown.", "Review passed, checks passed. Not said whether it's ready.",
        ])
        #expect(rows.map(\.isStale) == [true, false])
        #expect(rows.map(\.canAsk) == [false, true])
        #expect(rows[0].githubTitle == "See on GitHub")
        #expect(rows[0].glyph == .clock)
        #expect(list.text.contains("shoreline · as last saved on the Mac; when is unknown"))
        #expect(!list.text.contains("Oldest check"))
        #expect(!list.text.contains("Ask before you merge"))
    }

    @Test(arguments: [
        (nil, 5.0, "Studio Mac's last check failed. When it last worked isn't known. It tries again at 9:46."),
        (nil, -5.0, "Studio Mac's last check failed. When it last worked isn't known."),
        (-3.0, -5.0, "Studio Mac's last check failed. When it last worked isn't known."),
        (30.0, -5.0, "Studio Mac's last check failed. It last worked at 9:11 (30 min ago)."),
    ] as [(Double?, Double, String)])
    func aFailedChecksUnknownTimesAreNotMadeUp(last: Double?, next: Double, text: String) throws {
        var world = World(tickets: one)
        world.checks = [World.check("tidepool", minutesAgo: last, error: "no", nextIn: next)]
        #expect(try world.list().boxes.first?.contains("\(text) Its answer: “no”.") == true)
    }

    @Test(arguments: [(9.0, true), (10.0, true), (10.1, false), (17.0, false)])
    func overTenMinutesIsOld(minutes: Double, isFresh: Bool) throws {
        var world = World(tickets: one)
        world.checks = [World.check("tidepool", minutesAgo: minutes)]
        let list = try world.list()
        #expect(list.boxes.isEmpty == isFresh)
        #expect(list.rows.first?.isStale == !isFresh)
        if minutes == 17 {
            #expect(list.boxes == [
                "tidepool not checked since 9:24: Studio Mac last read it on GitHub 17 min ago. Pull requests may be missing or already merged.",
            ])
        }
    }

    @Test(arguments: [true, false])
    func noCheckSinceTheHostStartedIsNotCheckedYet(hasRecord: Bool) throws {
        var world = World(tickets: one)
        world.checks = hasRecord ? [World.check("tidepool", minutesAgo: nil)] : []
        let list = try world.list()
        #expect(list.boxes == ["Not checked yet: Studio Mac hasn't read tidepool's pull requests since it started. Some may be waiting."])
        #expect(list.rows.first?.facts == "Last saved: open, checks passed. When is unknown.")
        #expect(list.headingNotes.first == "last known")
    }

    @Test func notOnGitHubIsNeverChecked() throws {
        var world = World(tickets: [World.ticket(221), World.ticket(nil, repository: "shoreline")])
        world.checks = [World.check("tidepool", minutesAgo: 3), World.check("shoreline", minutesAgo: 1, watched: false)]
        let list = try world.list()
        #expect(list.text.contains("shoreline · not on GitHub, so never checked"))
        #expect(list.text.contains("Oldest check of these repositories: 3 min ago."))
        world.tickets = [World.ticket(5, repository: "shoreline")]
        #expect(try world.row().isStale)
    }

    @Test func aClockAheadOfThePhoneIsUnknown() throws {
        var world = World(tickets: one)
        world.checks = [World.check("tidepool", minutesAgo: -1)]
        let list = try world.list()
        #expect(list.boxes == [
            "Not known when tidepool was checked: Studio Mac's clock is ahead of this iPhone's. Pull requests may be missing or already merged.",
        ])
        #expect(list.rows.first?.isStale == true)
        #expect(!list.text.contains("ago"))
    }

    @Test func disconnectedShowsTheLastListDated() throws {
        var world = World(tickets: two + [World.ticket(90, pr: ["checks": "failure"])])
        world.isConnected = false
        world.asOf = World.now.addingTimeInterval(-16 * 60)
        let list = try world.list()
        #expect(list.headingNotes == ["as of 9:25", "1"])
        #expect(list.rows.map(\.facts) == [
            "Last saved: open, checks passed. When it was read is unknown.",
            "Last saved: open, checks passed. When it was read is unknown.",
            "Last saved: open, checks failed. When it was read is unknown.",
        ])
        #expect(list.rows.allSatisfy { $0.githubTitle == "See on GitHub" && !$0.canAsk })
        #expect(!list.text.contains("Oldest check"))
        let notice = try #require(HumanMergeList.disconnected(try world.input()))
        #expect(notice.title == "Not connected to Studio Mac")
        #expect(notice.text == "This is the Inbox as of 9:25 (16 min ago). Things may have changed since.")
        world.isConnected = true
        #expect(HumanMergeList.disconnected(try world.input()) == nil)
    }

    @Test func noSnapshotIsNotKnown() throws {
        let list = HumanMergeList(try World(tickets: one).input(snapshot: false))
        #expect(list.blocks == [.heading("Only you can merge", note: "not known"), .note("Not known until Studio Mac answers.")])
    }

    @Test func noneSavedSaysWhatItDoesNotProve() throws {
        var world = World(tickets: [
            World.ticket(nil), World.ticket(1, state: "closed", prState: "closed"), World.ticket(2, state: "accepted", prState: "closed"),
        ])
        world.checks = [World.check("tidepool", minutesAgo: 1)]
        let list = try world.list()
        #expect(list.headingNotes == ["none saved"])
        #expect(list.blocks[1] == .line(.question,
            "Oldest check of the open tickets' repositories: 1 min ago. Studio Mac has saved no open pull request into a protected branch. It can't tell yet whether it missed one, and no longer checks 2 finished tickets."
        ))
        #expect(!list.text.contains("Not checked: "))
        #expect(list.home == nil)
    }

    @Test func whileFinishedTicketsAreNotReadNoneSavedIsNotKnown() throws {
        var world = World(tickets: [World.ticket(nil)], left: ["c1": 41])
        let list = try world.list()
        #expect(list.headingNotes == ["not known"])
        #expect(list.text.contains("Studio Mac names no open pull request into a protected branch here. Some may be waiting."))
        #expect(!list.text.contains("has saved no"))
        #expect(list.home?.title == "Only you can merge: not known")
        world.isConnected = false
        #expect(try world.list().text.contains("Some may be waiting."))
    }

    @Test func noneSavedInARepositoryBesideAStaleOneDoesNotMeanNoneWait() throws {
        var world = World(tickets: [World.ticket(nil), World.ticket(nil, repository: "shoreline", ticket: ["id": "other"])])
        world.checks = [World.check("shoreline", minutesAgo: 1)]
        let list = try world.list()
        #expect(list.headingNotes == ["not known"])
        #expect(list.text.contains("shoreline · none saved, which doesn't mean none are waiting"))
        #expect(list.home?.title == "Only you can merge: not known")
    }

    @Test func disconnectedWithNoneSavedStillSaysItMayHaveMissedOne() throws {
        var world = World()
        world.isConnected = false
        let list = try world.list()
        #expect(list.headingNotes == ["as of 9:41"])
        #expect(list.text.contains("It can't tell yet whether it missed one."))
    }

    @Test(arguments: [(59.0, "less than 1 min ago"), (60, "1 min ago"), (3599, "59 min ago"), (3600, "1 h ago"), (172_799, "47 h ago"), (172_800, "2 days ago")] as [(Double, String)])
    func agesAreInWholeUnits(seconds: Double, words: String) {
        #expect(HumanMergeList.age(of: World.now.addingTimeInterval(-seconds), at: World.now) == words)
    }

    /// Whatever is known, no row says when it was read, and nothing says that none waits or that
    /// one should be merged.
    @Test(arguments: [0, 1, 2, 3, 4, 5])
    func noStateClaimsMoreThanIsKnown(index: Int) throws {
        var world = World(tickets: two)
        switch index {
        case 0: break
        case 1: world.tickets = []
        case 2: world.checks = [World.check("tidepool", minutesAgo: 20)]
        case 3: world.checks = nil
        case 4: world.isConnected = false
        default: world.left = ["c1": 41]
        }
        let list = try world.list()
        let text = list.text.lowercased()
        for claim in ["none found", "nothing waiting", "nothing needs", "up to date", "ready to merge", "merge on github", "is ready"] {
            #expect(!text.contains(claim))
        }
        for row in list.rows {
            #expect(!row.facts.contains("ago") && !row.facts.contains(":0") && !row.facts.contains("9:"))
        }
    }
}

struct HumanMergeListFinishedTicketTests {
    @Test func everyFinishedTicketTheHostNoLongerReadsIsCounted() throws {
        let world = World(
            tickets: [
                World.ticket(221), World.ticket(7, state: "accepted", prState: "closed"),
                World.ticket(1, state: "accepted", prState: "merged"), World.ticket(2, state: "accepted"),
                World.ticket(nil, state: "closed"), World.ticket(4, state: "closed", prState: "closed"),
            ]
        )
        #expect(try world.list().text.contains(
            "Not checked: 3 finished tickets whose pull request was closed or never seen. One may be open."
        ))
    }

    @Test func oneIsCountedInTheSingular() throws {
        let world = World(tickets: [World.ticket(221), World.ticket(nil, state: "closed")])
        #expect(try world.list().text.contains("Not checked: 1 finished ticket whose pull request was closed or never seen. It may be open."))
    }

    @Test func anOpenTicketsClosedPullRequestIsStillRead() throws {
        let world = World(tickets: [World.ticket(221), World.ticket(4, prState: "closed")])
        #expect(!(try world.list().text.contains("Not checked")))
    }

    @Test(arguments: [(1, "1 finished ticket isn't read here."), (41, "41 finished tickets aren't read here.")])
    func thoseTheSnapshotLeavesOutAreCounted(count: Int, words: String) throws {
        let list = try World(tickets: [World.ticket(221), World.ticket(7, state: "accepted", prState: "merged")], left: ["c1": count]).list()
        #expect(list.text.contains(
            "\(words) One with a waived review, or one whose pull request isn't checked any more, may have an open pull request."
        ))
        #expect(list.headingNotes == ["at least 1"])
        #expect(list.home?.title == "At least 1 only you can merge")
    }

    @Test func theyAreCountedAcrossTheOpenProjectsOnly() throws {
        var world = World(tickets: [World.ticket(221)], left: ["c1": 3, "c2": 4, "closed": 100])
        #expect(try world.list().text.contains("7 finished tickets aren't read here."))
        world.archivedCoordinators = ["c2"]
        #expect(try world.list().text.contains("3 finished tickets aren't read here."))
    }

    @Test func theyAreSaidWhileDisconnectedToo() throws {
        var world = World(tickets: [World.ticket(221)], left: ["c1": 3])
        world.isConnected = false
        #expect(try world.list().text.contains("3 finished tickets aren't read here."))
    }

    /// Those in the snapshot that aren't checked keep their line when no row names them.
    @Test func withNoRowsBothCountsShow() throws {
        let world = World(tickets: [World.ticket(nil), World.ticket(4, state: "closed", prState: "closed")], left: ["c1": 3])
        let text = try world.list().text
        #expect(text.contains("3 finished tickets aren't read here."))
        #expect(text.contains("Not checked: 1 finished ticket whose pull request was closed or never seen. It may be open."))
    }

    @Test func noneLeftOutIsNotMentioned() throws {
        let list = try World(tickets: [World.ticket(221)]).list()
        #expect(!list.text.contains("read here"))
        #expect(list.headingNotes == ["1"])
    }

    /// Counts that can't be right are no count.
    @Test func aCountBelowWhatTheSnapshotListsIsNotKnown() throws {
        let list = try World(tickets: [World.ticket(221)], left: ["c1": -1]).list()
        #expect(list.text.contains("How many finished tickets aren't read here isn't known. One may have an open pull request."))
        #expect(list.headingNotes == ["at least 1"])
    }

    @Test func aProjectsEarlierCoordinatorsPullRequestIsListedAsOld() throws {
        // Its coordinator is archived, though the project has another and stays open.
        var world = World(tickets: [World.ticket(34, coordinator: "c9", state: "accepted")])
        world.earlierCoordinator = "c9"
        let row = try world.row()
        #expect(row.isStale)
        #expect(row.facts == "Last saved: open, checks passed. When is unknown.")
    }
}

struct HumanMergeListHomeTests {
    @Test func homeCountsEveryRow() throws {
        let world = World(tickets: [World.ticket(221), World.ticket(90, pr: ["checks": "failure"])])
        #expect(try world.list().home == .init(title: "2 only you can merge", detail: "Not known which are ready or how current"))
    }

    @Test func eachHeadingCountsItsOwnRows() throws {
        let failing: [String: Any] = ["checks": "failure"]
        var world = World(tickets: [
            World.ticket(1), World.ticket(2), World.ticket(3, pr: failing), World.ticket(4, pr: failing), World.ticket(5, pr: failing),
        ])
        #expect(try world.list().headingNotes == ["2", "3"])
        #expect(try world.list().home?.title == "5 only you can merge")
        world.left = ["c1": 1]
        #expect(try world.list().headingNotes == ["at least 2", "at least 3"])
        #expect(try world.list().home?.title == "At least 5 only you can merge")
        world.tickets = [World.ticket(3, pr: failing)]
        #expect(try world.list().headingNotes == [nil, "at least 1"])
        #expect(try world.list().home?.title == "At least 1 only you can merge")
        world.checks = [World.check("tidepool", minutesAgo: 17)]
        #expect(try world.list().headingNotes == ["last known", "at least 1"])
        world.isConnected = false
        #expect(try world.list().headingNotes == ["as of 9:41", "at least 1"])
    }

    @Test func homeDoesNotCallADisconnectedListEmpty() throws {
        var world = World()
        #expect(try world.list().home == nil)
        world.isConnected = false
        #expect(try world.list().home?.title == "Only you can merge: not known")
    }
}

struct HumanMergeListOlderHostTests {
    /// A host from before these fields: the snapshot has none of them.
    private func older(_ tickets: [[String: Any]]) -> World {
        var world = World(tickets: tickets)
        world.checks = nil
        world.merges = nil
        world.countsTickets = false
        return world
    }

    @Test func itsPullRequestsShowAsUnknown() throws {
        let ticket = World.ticket(221, pr: ["unresolved_threads": NSNull(), "in_merge_queue": NSNull()])
        let list = try older([ticket]).list()
        #expect(list.rows.map(\.facts) == ["Last saved: open, checks passed. When is unknown."])
        #expect(list.boxes == [
            "Not known when tidepool was checked: Studio Mac runs a version of Wiffletree that doesn't say. Pull requests may be missing or already merged.",
        ])
        #expect(list.text.contains("How many finished tickets aren't read here isn't known."))
        #expect(list.home?.title == "At least 1 only you can merge")
    }

    @Test func noneSavedIsNotKnown() throws {
        let list = try older([]).list()
        #expect(list.headingNotes == ["not known"])
        #expect(list.home?.title == "Only you can merge: not known")
    }

    /// A host that counts tickets but keeps no list of its own names none of the finished ones.
    @Test func withoutTheHostsListAnyFinishedTicketMayHaveOne() throws {
        var world = older([World.ticket(221)])
        world.countsTickets = true
        world.left = ["c1": 2]
        #expect(try world.list().text.contains("2 finished tickets aren't read here. Any of them may have an open pull request."))
        world.left = ["c1": 1]
        #expect(try world.list().text.contains("1 finished ticket isn't read here. It may have an open pull request."))
    }
}
