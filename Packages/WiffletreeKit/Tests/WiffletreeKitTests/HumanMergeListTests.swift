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

    /// A ticket whose pull request passes everything, unless told otherwise.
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
    /// The sheet's lines under a section's title; none when there is no such section.
    func leftOut(_ title: String) -> [String] {
        leftOut.first { $0.title == title }?.lines ?? []
    }

    var leftOutText: String {
        leftOut.flatMap { [$0.title] + $0.lines }.joined(separator: "\n")
    }

    var reasons: [String] { leftOut("Not checked now") }

    /// Every word the list, Home and the sheet show.
    var text: String {
        (rows.map { "\($0.title) | \($0.place) | \($0.facts)" } + [note, home].compactMap(\.self) + [leftOutText])
            .joined(separator: "\n")
    }
}

private let nothingToShow = "No pull request to show."

/// A JSON value as a table writes it: JSON where it is JSON, else a string.
private func jsonValue(_ text: String) -> Any {
    (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)) ?? text
}

struct HumanMergeListRowTests {
    @Test func aPullRequestThatPassesShows() throws {
        let list = try World(tickets: [World.ticket(221)]).list()
        #expect(list.rows == [HumanMergeList.Row(
            id: "t221", projectID: "p1", number: 221, title: "Show thresholds on the station page",
            place: "Tide alerts · tidepool #221 into main", facts: "Review passed, checks passed.",
            url: URL(string: "https://github.com/o/tidepool/pull/221"), canAsk: true,
            question: "Is tidepool #221 ready for me to merge?"
        )])
        #expect(list.note == nil)
        #expect(list.home == "1 only you can merge")
        #expect(list.reasons.isEmpty)
    }

    /// Each fact alone, with every other one passing, as `aPullRequestThatPassesShows` has them.
    @Test(arguments: [
        ("passed", nil, [:], [:]),
        ("passed", "running", [:], [:]),
        ("passed", "blocked", [:], [:]),
        ("passed", "abandoned", [:], [:]),
        // Waived, or published with the human's approval: it never passed.
        ("blocked", "blocked", [:], ["waiver": "Old tiles flash once"]),
        ("blocked", "blocked", [:], ["published_cycle": "1"]),
        ("passed", "passed", ["checks": "none"], [:]),
        ("passed", "passed", ["checks": "pending"], [:]),
        ("passed", "passed", ["checks": "failure"], [:]),
        ("passed", "passed", ["checks": "neutral"], [:]),
        ("passed", "passed", ["draft": "true"], [:]),
        ("passed", "passed", ["merge_state": "dirty"], [:]),
        ("passed", "passed", ["merge_state": "blocked"], [:]),
        ("passed", "passed", ["merge_state": "behind"], [:]),
        ("passed", "passed", ["merge_state": "unstable"], [:]),
        ("passed", "passed", ["merge_state": "unknown"], [:]),
        ("passed", "passed", ["unresolved_threads": "1"], [:]),
        ("passed", "passed", ["in_merge_queue": "true"], [:]),
        ("assigned", "passed", [:], [:]),
        ("verifying", "passed", [:], [:]),
        ("failed", "passed", [:], [:]),
        ("passed", "passed", [:], ["keeper": #"{"unreviewed":{"head":"a","commits":1,"cycle":1}}"#]),
        ("passed", "passed", [:], ["keeper": #"{"tries":[{"problem":"checks","ended":"pushed"},{"problem":"conflict"}]}"#]),
        ("passed", "passed", [:], ["stacked_on": #""elsewhere""#]),
        ("passed", "passed", ["state": "closed"], [:]),
        ("passed", "passed", ["state": "merged"], [:]),
        ("passed", "passed", ["base": "feature/shell"], [:]),
    ] as [(String, String?, [String: String], [String: String])])
    func eachFactAloneLeavesItOut(state: String, review: String?, pr: [String: String], ticket: [String: String]) throws {
        let world = World(tickets: [
            World.ticket(90, state: state, review: review, pr: pr.mapValues(jsonValue), ticket: ticket.mapValues(jsonValue)),
        ])
        let list = try world.list()
        #expect(list.rows.isEmpty)
        #expect(list.note == nothingToShow)
        #expect(list.home == nil)
        #expect(!list.text.contains("#90"))
    }

    @Test(arguments: [
        ("passed", ["merge_state": "has_hooks"], [:]),
        ("passed", ["unresolved_threads": "null", "in_merge_queue": "null"], [:]),
        ("passed", [:], ["keeper": #"{"tries":[{"problem":"conflict","ended":{"thrown_away":"no"}}]}"#]),
        ("accepted", [:], [:]),
        // Only the review that counts: an earlier approval to publish doesn't matter.
        ("passed", [:], ["published_cycle": "1"]),
    ] as [(String, [String: String], [String: String])])
    func factsThatSayNothingAgainstItLetItShow(state: String, pr: [String: String], ticket: [String: String]) throws {
        let world = World(tickets: [
            World.ticket(1, state: state, pr: pr.mapValues(jsonValue), ticket: ticket.mapValues(jsonValue)),
        ])
        #expect(try world.row().facts == "Review passed, checks passed.")
    }

    @Test(arguments: [("open", false), ("merged", true), ("closed", true)] as [(String, Bool)])
    func aStackWaitsForItsParent(parentState: String, shows: Bool) throws {
        let world = World(tickets: [
            World.ticket(320, "Parent", prState: parentState, pr: ["base": "feature/shell"]),
            World.ticket(321, ticket: ["stacked_on": "t320"]),
        ])
        #expect(try world.list().rows.map(\.number) == (shows ? [321] : []))
    }

    @Test(arguments: [("assigned", false), ("accepted", true)] as [(String, Bool)])
    func aStackOnATicketWithoutAPullRequestWaitsWhileItIsOpen(parentState: String, shows: Bool) throws {
        let world = World(tickets: [
            World.ticket(nil, "Parent", state: parentState), World.ticket(321, ticket: ["stacked_on": "t0"]),
        ])
        #expect(try world.list().rows.map(\.number) == (shows ? [321] : []))
    }

    /// A waiver on a passed review names commits no review checked, so nothing may say it has none.
    @Test func aPassedReviewWithAWaiverSaysSo() throws {
        let world = World(tickets: [World.ticket(88, ticket: ["waiver": "One word"])])
        #expect(try world.row().facts == "Review passed with a waiver, checks passed.")
        let sheet = try world.list().leftOutText
        #expect(!sheet.contains("It has no unreviewed commits"))
        #expect(sheet.contains("One whose card says “with a waiver” does."))
    }

    @Test func pullRequestsWithOneNumberAreAskedAboutApart() throws {
        let world = World(tickets: [World.ticket(12), World.ticket(12, repository: "shoreline", ticket: ["id": "other"])])
        #expect(try world.list().rows.map(\.question) == [
            "Is tidepool #12 ready for me to merge?", "Is shoreline #12 ready for me to merge?",
        ])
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
    ] as [(String, Bool)])
    func onlyThePullRequestsOwnGitHubPageOpens(url: String, opens: Bool) throws {
        let row = try World(tickets: [World.ticket(221, pr: ["url": url])]).row()
        #expect((row.url != nil) == opens)
        #expect(row.facts.contains("can't be opened here") != opens)
    }

    @Test func askIsOnlyForAPhoneWithControl() throws {
        var world = World(tickets: [World.ticket(221)])
        #expect(try world.row().canAsk)
        world.hasControl = false
        #expect(try !world.row().canAsk)
    }
}

struct HumanMergeListMembershipTests {
    @Test(arguments: [
        ("main", true), ("release/1.2", true), ("staging", true), ("feature/shell", false), ("release/1/2", false),
    ] as [(String, Bool)])
    func onlyProtectedBasesAreListed(base: String, isListed: Bool) throws {
        let world = World(
            tickets: [World.ticket(221, pr: ["base": base])],
            repositories: [World.repository("tidepool", entries: ["staging"])]
        )
        #expect(try world.list().rows.map(\.number) == (isListed ? [221] : []))
    }

    @Test func theListSpansTheOpenProjects() throws {
        let world = World(tickets: [
            World.ticket(88, "Draw stations on the map", repository: "shoreline", coordinator: "c2"), World.ticket(221),
        ])
        #expect(try world.list().rows.map(\.place) == ["Tide alerts · tidepool #221 into main", "Station map · shoreline #88 into main"])
        #expect(try world.list().home == "2 only you can merge")
    }

    @Test func closedProjectsAreLeftOut() throws {
        var world = World(tickets: [World.ticket(221), World.ticket(nil, state: "closed")], left: ["c1": 9])
        world.archivedCoordinators = ["c1"]
        // Nor can a closed project's repository say that anything isn't checked.
        world.checks = [World.check("tidepool", minutesAgo: 90)]
        let list = try world.list()
        #expect(list.rows.isEmpty)
        #expect(list.note == nothingToShow)
        #expect(!list.leftOutText.contains("finished ticket"))
    }

    /// The host's list of finished tickets holds only their numbers, so nothing else is known.
    @Test func aFinishedTicketKnownByItsNumberOnlyIsNotShown() throws {
        var world = World(left: ["c1": 1])
        world.merges = ["p1": [["ticket_id": "t221", "number": 221, "base": "main"]]]
        let list = try world.list()
        #expect(list.rows.isEmpty)
        #expect(list.note == nothingToShow)
        #expect(list.home == nil)
        #expect(!list.text.contains("221"))
    }

    @Test func theHostsWordThatABaseIsProtectedCounts() throws {
        var world = World(tickets: [World.ticket(221, pr: ["base": "feature/x"])])
        #expect(try world.list().rows.isEmpty)
        world.merges = ["p1": [["ticket_id": "t221", "number": 221, "base": "feature/x"]]]
        #expect(try world.list().rows.map(\.number) == [221])
    }

    @Test(arguments: [true, false])
    func aBaseThatMayBeProtectedIsNotShown(isListed: Bool) throws {
        let world = World(
            tickets: [World.ticket(320, pr: ["base": "feature/shell"])],
            repositories: isListed ? [World.repository("tidepool", readsProtection: false)] : []
        )
        let list = try world.list()
        #expect(list.rows.isEmpty)
        #expect(list.note == nothingToShow)
        let name = isListed ? "tidepool" : "a repository"
        #expect(list.leftOut("Left out, though some may be open").contains(
            "Studio Mac couldn't read which branches are protected in \(name). Some open pull requests there aren't shown."
        ))
    }

    @Test func theBaseIsKnownToBeProtectedEvenWhenGitHubIsNotRead() throws {
        let world = World(tickets: [World.ticket(221)], repositories: [World.repository("tidepool", readsProtection: false)])
        #expect(try world.row().number == 221)
    }

    @Test func anEarlierCoordinatorsPullRequestIsNotShownAsTheHostNoLongerChecksIt() throws {
        // Its coordinator is archived, though the project has another and stays open.
        var world = World(tickets: [World.ticket(34, coordinator: "c9", state: "accepted")])
        world.earlierCoordinator = "c9"
        let list = try world.list()
        #expect(list.rows.isEmpty)
        #expect(list.note == nothingToShow)
        #expect(list.leftOutText.contains("Open pull requests of a coordinator you archived, which Studio Mac no longer checks."))
    }
}

struct HumanMergeListUncheckedTests {
    private let one = [World.ticket(221)]
    private let two = [World.ticket(221), World.ticket(88, "Draw stations", repository: "shoreline", coordinator: "c2")]

    @Test func aFailedCheckHidesItsRowsAndSaysSinceWhenInOneLine() throws {
        var world = World(tickets: one)
        world.checks = [World.check("tidepool", minutesAgo: 17, error: " gh auth login needed\n", nextIn: 19)]
        let list = try world.list()
        #expect(list.rows.isEmpty)
        #expect(list.note == "Pull requests not checked since 9:24.")
        #expect(list.home == "Pull requests not checked since 9:24.")
        #expect(list.reasons == [
            "Studio Mac's last check of tidepool failed.", "It last worked at 9:24 (17 min ago).", "It tries again at 10:00.",
            "The check's answer: “gh auth login needed”",
        ])
    }

    @Test(arguments: [
        (nil, 5.0, "Pull requests not checked.", ["It tries again at 9:46."]),
        (nil, -5.0, "Pull requests not checked.", []),
        (-3.0, -5.0, "Pull requests not checked.", []),
        (30.0, -5.0, "Pull requests not checked since 9:11.", ["It last worked at 9:11 (30 min ago)."]),
    ] as [(Double?, Double, String, [String])])
    func aFailedChecksUnknownTimesAreNotMadeUp(last: Double?, next: Double, line: String, times: [String]) throws {
        var world = World(tickets: one)
        world.checks = [World.check("tidepool", minutesAgo: last, error: "no", nextIn: next)]
        let list = try world.list()
        #expect(list.note == line)
        #expect(list.reasons == ["Studio Mac's last check of tidepool failed."] + times + ["The check's answer: “no”"])
    }

    /// The error is text from outside, kept as it is.
    @Test func aFailedChecksAnswerIsKeptAsItIsWritten() throws {
        let error = "**bold** [a link](https://evil.example) <b>\nsecond line"
        var world = World(tickets: one)
        world.checks = [World.check("tidepool", minutesAgo: 3, error: error)]
        #expect(try world.list().reasons.last == "The check's answer: “\(error)”")
    }

    @Test(arguments: [(9.0, true), (10.0, true), (10.1, false), (17.0, false)] as [(Double, Bool)])
    func aCheckOverTenMinutesOldHidesItsRows(minutes: Double, isFresh: Bool) throws {
        var world = World(tickets: one)
        world.checks = [World.check("tidepool", minutesAgo: minutes)]
        let list = try world.list()
        #expect(list.rows.map(\.number) == (isFresh ? [221] : []))
        #expect((list.note == nil) == isFresh)
        if minutes == 17 {
            #expect(list.note == "Pull requests not checked since 9:24.")
            #expect(list.home == "Pull requests not checked since 9:24.")
            #expect(list.reasons == ["Studio Mac last checked tidepool at 9:24 (17 min ago)."])
        }
    }

    @Test(arguments: [true, false])
    func noCheckSinceTheHostStartedHidesItsRows(hasRecord: Bool) throws {
        var world = World(tickets: one)
        world.checks = hasRecord ? [World.check("tidepool", minutesAgo: nil)] : []
        let list = try world.list()
        #expect(list.rows.isEmpty)
        #expect(list.note == "Pull requests not checked.")
        #expect(list.reasons == ["Studio Mac hasn't checked tidepool since it started."])
    }

    /// Two clocks are rarely the same to the second; further apart, they say nothing.
    @Test(arguments: [(59.0, true), (60.0, true), (61.0, false)] as [(Double, Bool)])
    func aCheckUpToAMinuteAheadOfThePhoneWasJustNow(seconds: Double, counts: Bool) throws {
        var world = World(tickets: one)
        world.checks = [World.check("tidepool", minutesAgo: -seconds / 60)]
        let list = try world.list()
        #expect(list.rows.map(\.number) == (counts ? [221] : []))
        #expect(list.note == (counts ? nil : "Pull requests not checked."))
        #expect(list.reasons == (counts ? [] : ["Studio Mac's clock is ahead of this iPhone's, so when it checked tidepool isn't known."]))
    }

    @Test func aFailedChecksLastGoodOneJustAheadWasJustNowToo() throws {
        var world = World(tickets: one)
        world.checks = [World.check("tidepool", minutesAgo: -0.5, error: "no")]
        let list = try world.list()
        #expect(list.note == "Pull requests not checked since 9:41.")
        #expect(list.reasons.contains("It last worked at 9:41 (less than 1 min ago)."))
    }

    /// A host from before these fields: the snapshot has none of them.
    @Test func anOlderHostThatDoesNotSayHidesItsRows() throws {
        let ticket = World.ticket(221, pr: ["unresolved_threads": NSNull(), "in_merge_queue": NSNull()])
        var world = World(tickets: [ticket])
        world.checks = nil
        world.merges = nil
        world.countsTickets = false
        let list = try world.list()
        #expect(list.rows.isEmpty)
        #expect(list.note == "Pull requests not checked.")
        #expect(list.reasons == ["Studio Mac runs a version of Wiffletree that doesn't say when it checked tidepool."])
        #expect(list.leftOutText.contains("How many finished tickets this iPhone doesn't read isn't known."))
    }

    @Test func notOnGitHubIsNeverCheckedAndOnlyTheSheetSaysSo() throws {
        var world = World(tickets: [World.ticket(221), World.ticket(5, repository: "shoreline")])
        world.checks = [World.check("tidepool", minutesAgo: 3), World.check("shoreline", minutesAgo: 1, watched: false)]
        let list = try world.list()
        #expect(list.rows.map(\.number) == [221])
        #expect(list.note == nil)
        #expect(list.reasons.isEmpty)
        #expect(list.leftOutText.contains("shoreline isn't on GitHub, so it's never checked."))
        world.checks = [
            World.check("tidepool", minutesAgo: 3, watched: false), World.check("shoreline", minutesAgo: 1, watched: false),
        ]
        #expect(try world.list().note == nothingToShow)
        #expect(try world.list().leftOutText.contains("tidepool and shoreline aren't on GitHub, so they're never checked."))
        // One not on GitHub isn't one of several that could be checked.
        world.checks = [World.check("tidepool", minutesAgo: 17), World.check("shoreline", minutesAgo: 1, watched: false)]
        #expect(try world.list().note == "Pull requests not checked since 9:24.")
    }

    @Test func theOnlyOneOfSeveralThatCannotBeCheckedIsNamedAndTheOthersShow() throws {
        var world = World(tickets: two)
        world.checks = [World.check("tidepool", minutesAgo: 17, error: "no"), World.check("shoreline", minutesAgo: 1)]
        let list = try world.list()
        #expect(list.rows.map(\.number) == [88])
        #expect(list.note == "Pull requests in tidepool not checked since 9:24.")
        #expect(list.home == "1 only you can merge")
    }

    @Test func withNoneToShowHomeSaysTheSameLine() throws {
        var world = World(tickets: [World.ticket(221), World.ticket(nil, repository: "shoreline", ticket: ["id": "other"])])
        world.checks = [World.check("shoreline", minutesAgo: 1)]
        let list = try world.list()
        #expect(list.note == "Pull requests in tidepool not checked.")
        #expect(list.home == "Pull requests in tidepool not checked.")
    }

    @Test func severalThatAllFailShareOneLineSinceTheOldest() throws {
        var world = World(tickets: two)
        world.checks = [World.check("tidepool", minutesAgo: 17), World.check("shoreline", minutesAgo: 30, error: "no")]
        let list = try world.list()
        #expect(list.rows.isEmpty)
        #expect(list.note == "Pull requests not checked since 9:11.")
        #expect(list.reasons == [
            "Studio Mac last checked tidepool at 9:24 (17 min ago).", "Studio Mac's last check of shoreline failed.",
            "It last worked at 9:11 (30 min ago).", "It tries again at 9:42.", "The check's answer: “no”",
        ])
        // One whose last check isn't known leaves the line without a time.
        world.checks = [World.check("tidepool", minutesAgo: 17), World.check("shoreline", minutesAgo: nil)]
        #expect(try world.list().note == "Pull requests not checked.")
    }

    @Test func severalOfMoreThatFailAreSomeOfThem() throws {
        var world = World(tickets: two + [World.ticket(7, repository: "boathouse")])
        world.repositories.append(World.repository("boathouse"))
        world.checks = [
            World.check("tidepool", minutesAgo: 17), World.check("shoreline", minutesAgo: 12), World.check("boathouse", minutesAgo: 1),
        ]
        let list = try world.list()
        #expect(list.rows.map(\.number) == [7])
        #expect(list.note == "Some pull requests not checked since 9:24.")
    }

    @Test func aRepositoryTheSnapshotDoesNotListHasNoNameToSay() throws {
        let world = World(tickets: two, repositories: [World.repository("shoreline")], checks: [World.check("shoreline", minutesAgo: 1)])
        #expect(try world.list().note == "Some pull requests not checked.")
    }

    @Test func anOpenTicketWithoutAPullRequestHasItsRepositoryChecked() throws {
        var world = World(tickets: one + [World.ticket(nil, repository: "shoreline", state: "assigned")])
        world.checks = [World.check("tidepool", minutesAgo: 1)]
        #expect(try world.list().note == "Pull requests in shoreline not checked.")
    }

    @Test func aRepositoryNoLongerWatchedSaysNothing() throws {
        var world = World(tickets: one + [World.ticket(88, repository: "shoreline", state: "accepted", prState: "merged")])
        world.checks = [World.check("tidepool", minutesAgo: 1), World.check("shoreline", minutesAgo: 500, error: "gone")]
        let list = try world.list()
        #expect(list.note == nil)
        #expect(list.reasons.isEmpty)
        // An accepted ticket's open pull request is still watched.
        world.tickets = one + [World.ticket(88, repository: "shoreline", state: "accepted")]
        #expect(try world.list().note == "Pull requests in shoreline not checked since 1:21.")
    }

    @Test func disconnectedShowsNoRowAndLeavesTheLineToTheNotice() throws {
        var world = World(tickets: two)
        #expect(try world.list().rows.map(\.number) == [221, 88])
        // Only the connection changes: the last snapshot's checks still look fresh.
        world.isConnected = false
        #expect(try world.list().rows.isEmpty)
        world.asOf = World.now.addingTimeInterval(-16 * 60)
        // What the last snapshot says of a check says nothing now.
        world.checks = [World.check("tidepool", minutesAgo: 90, error: "no")]
        let list = try world.list()
        #expect(list.rows.isEmpty)
        #expect(list.note == nil)
        #expect(list.home == "Pull requests not checked: not connected.")
        #expect(list.reasons == ["This iPhone isn't connected to Studio Mac, so none are shown."])
        let notice = try #require(HumanMergeList.disconnected(try world.input()))
        #expect(notice.title == "Not connected to Studio Mac")
        #expect(notice.text == "This is the Inbox as of 9:25 (16 min ago). Things may have changed since.")
        world.isConnected = true
        #expect(HumanMergeList.disconnected(try world.input()) == nil)
    }

    @Test func beforeASnapshotTheOneLineSaysSo() throws {
        let list = HumanMergeList(try World(tickets: one).input(snapshot: false))
        #expect(list.rows.isEmpty)
        #expect(list.note == "Pull requests not known until Studio Mac answers.")
        #expect(list.home == "Pull requests not known until Studio Mac answers.")
        #expect(list.reasons == ["Studio Mac hasn't answered yet, so none are shown."])
        #expect(list.leftOut.map(\.title) == ["Not checked now", "What it shows", "Left out, though some may be open"])
        #expect(list.leftOut("Left out, though some may be open").suffix(2) == [
            "Pull requests that no Wiffletree ticket made, such as ones opened by hand.", "Pull requests of closed projects.",
        ])
    }

    /// The Inbox's banner says "Not connected" then, so the list's line would say it again.
    @Test func beforeASnapshotAStoppedConnectionLeavesTheLineToTheBanner() throws {
        var input = try World(tickets: one).input(snapshot: false)
        let waiting = HumanMergeList(input)
        input.isStopped = true
        let stopped = HumanMergeList(input)
        #expect(stopped.note == nil)
        #expect(stopped.leftOut == waiting.leftOut)
    }

    @Test(arguments: [(59.0, "less than 1 min ago"),(60, "1 min ago"), (3599, "59 min ago"), (3600, "1 h ago"), (172_799, "47 h ago"), (172_800, "2 days ago")] as [(Double, String)])
    func agesAreInWholeUnits(seconds: Double, words: String) {
        #expect(HumanMergeList.age(of: World.now.addingTimeInterval(-seconds), at: World.now) == words)
    }

    /// Whatever is known, nothing says that none waits, nor calls one ready.
    @Test(arguments: [0, 1, 2, 3, 4])
    func noStateClaimsMoreThanIsKnown(index: Int) throws {
        var world = World(tickets: two)
        switch index {
        case 0: break
        case 1: world.tickets = []
        case 2: world.checks = [World.check("tidepool", minutesAgo: 20)]
        case 3: world.isConnected = false
        default: world.left = ["c1": 41]
        }
        let list = try world.list()
        let text = list.text.lowercased()
        for claim in ["none found", "nothing waiting", "nothing needs", "none waiting", "up to date", "ready", "don't merge", "none saved"] {
            #expect(!text.contains(claim), "\(claim)")
        }
    }
}

struct HumanMergeListSheetTests {
    @Test func theSheetSaysWhatTheListLeavesOut() throws {
        let list = try World(tickets: [World.ticket(221)]).list()
        #expect(HumanMergeList.leftOutTitle == "What this list leaves out")
        #expect(list.leftOut == [
            HumanMergeList.Section(title: "What it shows", lines: [
                "Open pull requests into protected branches, only when all of the following is known.",
                "The ticket's latest review passed. A blocked review doesn't count, even a waived one.",
                "The checks passed. No checks, running checks and failed checks don't count.",
                "It isn't a draft or in the merge queue, has no unresolved thread, and GitHub says it merges cleanly.",
                "The PR keeper reports no unreviewed commits and no try running, and nothing it's stacked on is still open.",
                "Its ticket isn't assigned, being verified or failed.",
                "Studio Mac's last check of its repository worked, no more than 10 minutes ago.",
                "This iPhone is connected.",
                "One shown here may still have commits no review checked, as this iPhone doesn't compare it with the reviewed commit. One whose card says “with a waiver” does.",
                "One its coordinator is holding can still show, because Studio Mac doesn't send that yet.",
                "Studio Mac says when it checked a repository, not when it read each pull request. One shown here may have changed or merged.",
            ]),
            HumanMergeList.Section(title: "Left out, though some may be open", lines: [
                "Pull requests that don't pass all of the above. Their projects' tickets still show them.",
                "Pull requests in repositories that aren't on GitHub, which are never checked.",
                "Pull requests into a branch that may be protected, when Studio Mac couldn't read which branches are.",
                "Pull requests that no Wiffletree ticket made, such as ones opened by hand.",
                "Pull requests of closed projects.",
            ]),
        ])
    }

    @Test(arguments: [
        (1, "This iPhone doesn't read 1 finished ticket. It may have an open pull request."),
        (41, "This iPhone doesn't read 41 finished tickets. One may have an open pull request."),
        (-2, "How many finished tickets this iPhone doesn't read isn't known. One may have an open pull request."),
    ] as [(Int, String)])
    func finishedTicketsNotReadAreCounted(count: Int, line: String) throws {
        let list = try World(tickets: [World.ticket(221)], left: ["c1": count]).list()
        #expect(list.leftOut("Left out, though some may be open")[1] == line)
        // The count says nothing about the rows, which are only those that are shown.
        #expect(list.home == "1 only you can merge")
    }

    @Test func theyAreCountedAcrossTheOpenProjectsOnly() throws {
        var world = World(tickets: [World.ticket(221)], left: ["c1": 3, "c2": 4, "closed": 100])
        #expect(try world.list().leftOutText.contains("doesn't read 7 finished tickets."))
        world.archivedCoordinators = ["c2"]
        #expect(try world.list().leftOutText.contains("doesn't read 3 finished tickets."))
        world.isConnected = false
        #expect(try world.list().leftOutText.contains("doesn't read 3 finished tickets."))
    }

    @Test func finishedTicketsTheHostNoLongerChecksAreCounted() throws {
        var world = World(tickets: [
            World.ticket(221), World.ticket(7, state: "accepted", prState: "closed"),
            World.ticket(1, state: "accepted", prState: "merged"), World.ticket(2, state: "accepted"),
            World.ticket(nil, state: "closed"), World.ticket(4, state: "closed", prState: "closed"),
            World.ticket(5, prState: "closed"),
        ])
        #expect(try world.list().leftOutText.contains(
            "Studio Mac no longer checks 3 finished tickets whose pull request was closed or never seen. One may be open."
        ))
        world.tickets = [World.ticket(nil, state: "closed")]
        #expect(try world.list().leftOutText.contains(
            "Studio Mac no longer checks 1 finished ticket whose pull request was closed or never seen. It may be open."
        ))
    }

    /// It says what may be missing without naming any pull request as waiting.
    @Test func itNamesNoPullRequest() throws {
        var world = World(
            tickets: [
                World.ticket(221, pr: ["checks": "failure"]), World.ticket(320, pr: ["base": "feature/shell"]),
                World.ticket(34, coordinator: "c9", state: "accepted"),
            ],
            left: ["c1": 1],
            repositories: [World.repository("tidepool", readsProtection: false)]
        )
        world.earlierCoordinator = "c9"
        world.merges = ["p1": [["ticket_id": "finished", "number": 12, "base": "main"]]]
        let text = try world.list().leftOutText
        for named in ["#", "221", "320", "34", "Show thresholds"] {
            #expect(!text.contains(named), "\(named)")
        }
    }
}
