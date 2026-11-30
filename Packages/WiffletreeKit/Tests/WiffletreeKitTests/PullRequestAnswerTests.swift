import Foundation
import Testing
@testable import WiffletreeKit

/// A workspace whose host sends answers, as its JSON has it.
private struct Answered {
    /// 9:41, in seconds since the epoch, in the zone the tests write times in.
    static let now = Date(timeIntervalSince1970: 9 * 3600 + 41 * 60)

    static func ms(minutesAgo: Double) -> Int { Int((now.timeIntervalSince1970 - minutesAgo * 60) * 1000) }

    /// Ready, unless told otherwise. A value of nil leaves its field out.
    static func row(_ number: Int = 221, _ changes: [String: Any?] = [:]) -> [String: Any] {
        var row: [String: Any] = [
            "ticket_id": "t\(number)", "project_id": "p1", "title": "Show thresholds", "repository": "o/tidepool", "number": number,
            "base": "main", "head": "4be19c0aa1", "url": "https://github.com/o/tidepool/pull/\(number)", "answer": "ready",
            "said_at": ms(minutesAgo: 21), "read_at": ms(minutesAgo: 1), "review": "passed",
        ]
        for (key, value) in changes { row[key] = value }
        return row
    }

    static func ticket(_ number: Int, state: String = "passed", checks: String = "success") -> [String: Any] {
        [
            "id": "t\(number)", "coordinator_id": "c1", "repository_id": "r1", "title": "Show thresholds", "brief": "", "branch": "b",
            "state": state, "verification": ["cycle": 1, "max_rounds": 3, "outcome": "passed", "rounds": []],
            "pull_request": [
                "number": number, "url": "https://github.com/o/tidepool/pull/\(number)", "state": "open", "draft": false, "base": "main",
                "head": "4be19c0aa1", "merge_state": "clean", "checks": checks,
            ],
        ]
    }

    var answers: Any? = [Answered.row()]
    var attention: [[String: Any]] = []
    var tickets: [[String: Any]] = []
    var checks: [[String: Any]] = [["repository_id": "r1", "checked_at": Answered.ms(minutesAgo: 1), "watched": true]]
    var unwatched: Any? = [String: Int]()
    var owned = 0
    var isConnected = true
    var hasAnswered = true
    var now = Answered.now

    func snapshot() throws -> Snapshot {
        var json: [String: Any] = [
            "projects": [["id": "p1", "name": "Tide alerts"], ["id": "closed", "name": "Old"]],
            "sessions": [[
                "id": "c1", "project_id": "p1", "name": "c1", "role": "project_orchestrator", "provider": "claude", "status": "ready",
            ]],
            "attention": attention, "tickets": tickets, "tickets_owned": ["c1": owned], "pull_request_checks": checks,
            "repositories": [["id": "r1", "name": "tidepool", "base": "origin/main", "github": ["owner": "o", "name": "tidepool"]]],
        ]
        json["pull_request_answers"] = answers
        json["pull_requests_unwatched"] = unwatched
        return try HostJSON.decoder.decode(Snapshot.self, from: JSONSerialization.data(withJSONObject: json)).withoutClosedProjects()
    }

    func list() throws -> HumanMergeList {
        HumanMergeList(.init(
            snapshot: try snapshot(), asOf: now, hostName: "Studio Mac", isConnected: isConnected, hasAnswered: hasAnswered,
            hasControl: true, now: now, time: time))
    }

    func ready() throws -> ReadyPullRequests { ReadyPullRequests(in: try snapshot(), isConnected: isConnected, at: now) }

    func standing() throws -> PullRequestAnswer.Standing {
        let snapshot = try snapshot()
        let answer = try #require(snapshot.pullRequestAnswers?.first)
        let titles = Dictionary(snapshot.tickets.map { ($0.id, $0.title) }, uniquingKeysWith: { $1 })
        return answer.standing(isConnected: isConnected, at: now, titles: titles, time: time)
    }

    private var time: @Sendable (Date) -> String {
        { date in
            let minutes = Int(date.timeIntervalSince1970 / 60)
            return "\(minutes / 60):\(String(format: "%02d", minutes % 60))"
        }
    }
}

private func words(_ list: HumanMergeList) -> String {
    (list.rows.map { "\($0.title) \($0.place) \($0.facts) \($0.said ?? "")" } + [list.note, list.home].compactMap(\.self))
        .joined(separator: "\n")
}

struct ReadyRuleTests {
    @Test func aReadyOneShowsWithItsWords() throws {
        let list = try Answered().list()
        let row = try #require(list.rows.first)
        #expect(list.isAnswered && list.title == "Ready to merge")
        #expect(row.title == "Show thresholds")
        #expect(row.place == "Tide alerts · tidepool #221 into main")
        #expect(row.facts == "Review passed, checks passed." && row.tone == .good)
        #expect(row.said == "Coordinator said ready at 9:20")
        #expect(row.url?.absoluteString == "https://github.com/o/tidepool/pull/221")
        #expect(!row.canAsk)
        #expect(list.note == nil && list.home == nil)
    }

    /// No row, section, count or word of one that isn't ready, whatever else its row says.
    @Test(arguments: ["held", "look_again", "not_said", "not_yet", "unknown", "READY", "ready_soon", ""])
    func oneNotAnsweredReadyNeverShows(answer: String) throws {
        let row = Answered.row(221, [
            "answer": answer, "reason": "Ready once #221 merges", "was": ["kind": "ready"], "hand_check": "Merge it", "waiver": "w",
        ])
        let world = Answered(answers: [row], tickets: [Answered.ticket(221)])
        let list = try world.list()
        #expect(try list.rows.isEmpty && world.ready().count == 0)
        let shown = words(list).lowercased()
        #expect(!shown.contains("ready") && !shown.contains("merge") && !shown.contains("221"))
        #expect(try world.snapshot().ticketTable(of: "c1", ready: world.ready()).needingYou.isEmpty)
    }

    /// Held ones beside a ready one add nothing.
    @Test func onlyTheReadyOneCounts() throws {
        let others = ["held", "look_again", "not_said", "not_yet", "unknown"].enumerated().map { index, answer in
            Answered.row(300 + index, ["answer": answer])
        }
        let world = Answered(answers: others + [Answered.row()])
        #expect(try world.list().rows.map(\.number) == [221])
        #expect(try world.ready().answers.map(\.number) == [221])
    }

    nonisolated static let reads: [(minutesAgo: Double?, isReady: Bool)] = [
        (0, true), (9.99, true), (10, false), (11, false), (nil, false), (-1, true), (-1.01, false), (-60, false),
    ]

    @Test(arguments: reads)
    func itsOwnReadMustBeFresh(minutesAgo: Double?, isReady: Bool) throws {
        let world = Answered(answers: [Answered.row(221, ["read_at": minutesAgo.map { Answered.ms(minutesAgo: $0) }])])
        #expect(try world.list().rows.count == (isReady ? 1 : 0))
        #expect(try world.ready().count == (isReady ? 1 : 0))
        #expect(try world.standing().kind == (isReady ? .ready : .unknown))
    }

    @Test func aDisconnectedPhoneShowsNoneReady() throws {
        let world = Answered(isConnected: false)
        #expect(try world.list().rows.isEmpty)
        #expect(try world.list().note == nil)
        #expect(try world.list().home == "Pull requests not checked: not connected.")
        #expect(try world.ready().count == 0)
        #expect(try world.standing().word == "Not checked now")
    }

    @Test(arguments: ["none", "running", "blocked", "unknown", "reviewed_by_magic", ""])
    func aReviewThatCannotBeReadyTakesItAway(review: String) throws {
        let world = Answered(answers: [Answered.row(221, ["review": review])])
        #expect(try world.list().rows.isEmpty && world.ready().count == 0)
    }

    nonisolated static let reviews: [(review: String, waiver: String?, findings: Int?, facts: String)] = [
        ("passed", nil, nil, "Review passed, checks passed."),
        ("passed", "Typo only", nil, "Review passed with a waiver, checks passed. “Typo only”"),
        ("waived", "Old tiles flash once", 1, "Review waived with 1 open finding, checks passed. “Old tiles flash once”"),
        ("waived", nil, nil, "Review waived, checks passed."),
        ("approved_blocked", nil, 2, "Review blocked with 2 open findings · published with your approval, checks passed."),
    ]

    @Test(arguments: reviews)
    func theReviewIsNeverHidden(review: String, waiver: String?, findings: Int?, facts: String) throws {
        let world = Answered(answers: [Answered.row(221, ["review": review, "waiver": waiver, "open_findings": findings])])
        let row = try #require(try world.list().rows.first)
        #expect(row.facts == facts)
        #expect((row.tone == .good) == (review == "passed" && waiver == nil))
    }

    @Test(arguments: [
        "http://github.com/o/tidepool/pull/221", "https://github.com.evil.example/o/tidepool/pull/221",
        "https://evil.example/github.com/o/tidepool/pull/221", "https://github.com/o/tidepool/pull/222",
        "https://user@github.com/o/tidepool/pull/221", "https://github.com/o/tidepool/pull/221/files",
        "javascript:alert(1)", "https://github.com/o/tidepool/pull/221#x", "",
    ])
    func anAddressThatIsNotItsPageHasNoButton(url: String) throws {
        let row = try #require(try Answered(answers: [Answered.row(221, ["url": url])]).list().rows.first)
        #expect(row.url == nil)
        #expect(row.facts.hasSuffix("It has no GitHub address yet, so it can't be opened here."))
    }

    @Test func aRowWithoutARepositoryOrAddressStillShows() throws {
        let world = Answered(answers: [Answered.row(221, ["url": nil, "repository": nil, "said_at": nil])])
        let row = try #require(try world.list().rows.first)
        #expect(row.place == "Tide alerts · #221 into main" && row.url == nil && row.said == "Coordinator said ready")
    }

    @Test func aClosedProjectsIsLeftOut() throws {
        let world = Answered(answers: [Answered.row(221, ["project_id": "closed"]), Answered.row(222, ["project_id": "gone"])])
        #expect(try world.list().rows.isEmpty && world.ready().count == 0)
    }

    @Test func itExpiresTenMinutesAfterTheOldestRead() throws {
        let rows = [Answered.row(221), Answered.row(222, ["read_at": Answered.ms(minutesAgo: 4)])]
        let expires = try #require(try Answered(answers: rows).ready().expires)
        #expect(expires.timeIntervalSince(Answered.now) == 6 * 60)
        #expect(try Answered(answers: []).ready().expires == nil)
    }

    /// Titles and bases are agents' words: one line, with nothing that hides or reorders.
    @Test func aRowsWordsAreOnePlainLine() throws {
        let world = Answered(answers: [Answered.row(221, [
            "title": "**Bold**\n[x](https://e.example)\u{202e}\u{7}", "base": "ma\u{200b}in\u{1b}[31m", "review": "waived",
            "waiver": "שלום\u{202e}\nnext",
        ])])
        let row = try #require(try world.list().rows.first)
        #expect(row.title == "**Bold** [x](https://e.example)")
        #expect(row.place.hasSuffix("into main[31m"))
        #expect(row.facts.hasSuffix("“\u{2068}שלום next\u{2069}”"))
    }
}

struct UnknownAnswerTests {
    /// A value this version doesn't know, or of another kind, is kept as not ready.
    @Test(arguments: ["answer", "review", "read_at"])
    func aValueOfTheWrongKindIsNotReady(field: String) throws {
        for value: Any in [7.5, ["ready"], ["ready": true], true, NSNull()] where !(field == "read_at" && value is Double) {
            let world = Answered(answers: [Answered.row(221, [field: value]), Answered.row(222)])
            #expect(try world.ready().answers.map(\.number) == [222])
            #expect(try world.snapshot().pullRequestAnswers?.count == 2)
        }
    }

    @Test(arguments: ["ticket_id", "project_id", "number"])
    func aRowThatCannotBePlacedIsDroppedAlone(field: String) throws {
        for row in [Answered.row(221, [field: nil]), Answered.row(221, [field: ["x"]])] {
            let world = Answered(answers: [row, Answered.row(222)])
            #expect(try world.snapshot().pullRequestAnswers?.map(\.number) == [222])
        }
    }

    @Test func otherFieldsOfTheWrongKindAreLeftOut() throws {
        let world = Answered(answers: [Answered.row(221, [
            "title": 1, "repository": 2, "base": [], "head": true, "url": 3, "reason": 4, "was": 5, "lifts": "x", "hand_check": 6,
            "said_at": "x", "waiver": 7, "open_findings": "x", "something_new": ["a": 1],
        ])])
        let row = try #require(try world.list().rows.first)
        #expect(row.url == nil && row.title.isEmpty)
    }

    /// Never taken for an older host's, which would show part A's list in its place.
    @Test func aListThatCannotBeReadIsAnEmptyList() throws {
        for value: Any in ["x", 1, ["a": 1]] {
            let world = Answered(answers: value, tickets: [Answered.ticket(221)])
            #expect(try world.snapshot().pullRequestAnswers?.isEmpty == true)
            #expect(try world.list().rows.isEmpty && world.list().isAnswered)
        }
    }

    @Test func liftsOfEachKindAreRead() throws {
        let lifts: [Any] = [
            ["merged": "o/tidepool#221"], ["recheck": ["ticket": "t", "after_cycle": 1, "contains": "abc"]],
            ["recheck": ["ticket": "t", "after_cycle": 1]], ["moon": "full"], "x", ["recheck": 1],
        ]
        let answer = try #require(try Answered(answers: [Answered.row(221, ["lifts": lifts])]).snapshot().pullRequestAnswers?.first)
        #expect(answer.lifts == [
            .merged("o/tidepool#221"), .recheck(ticket: "t", contains: "abc"), .recheck(ticket: "t", contains: nil), .unknown, .unknown, .unknown,
        ])
    }
}

struct HostVersionTests {
    /// v0.26.0 and older send no list: part A's stays, and nothing of it counts.
    @Test func withoutAListPartAStays() throws {
        let world = Answered(answers: nil, tickets: [Answered.ticket(221)])
        let list = try world.list()
        #expect(!list.isAnswered && list.title == "Only you can merge")
        #expect(list.rows.map(\.number) == [221] && list.home == "1 only you can merge")
        #expect(list.rows[0].said == nil && list.rows[0].tone == .plain && list.rows[0].canAsk)
        #expect(!words(list).lowercased().contains("ready"))
        #expect(try world.ready().count == 0)
    }

    /// With a list, what passes part A's rule but isn't answered ready doesn't show beside it.
    @Test(arguments: [0, 1])
    func withAListPartAsIsNotShown(ready: Int) throws {
        let world = Answered(answers: ready == 0 ? [] : [Answered.row(88)], tickets: [Answered.ticket(221)])
        let list = try world.list()
        #expect(list.rows.map(\.number) == (ready == 0 ? [] : [88]))
        #expect(list.note == (ready == 0 ? "No pull request to show." : nil))
        #expect(list.title == "Ready to merge" && list.home == nil)
    }

    /// What v0.27.0 sends: no hand check anywhere, `lifts` with only its own two kinds.
    @Test func v0270sRowsAreRead() throws {
        let json = #"""
            [{"ticket_id":"t1","project_id":"p1","title":"One","repository":"o/tidepool","number":1,"base":"main","head":"aa11bb22",
              "url":"https://github.com/o/tidepool/pull/1","answer":"ready","said_at":33600000,"read_at":34800000,"review":"waived",
              "waiver":"Filed for later","open_findings":1},
             {"ticket_id":"t2","project_id":"p1","title":"Two","repository":"o/tidepool","number":2,"base":"main","head":"aa11bb22",
              "answer":"held","reason":"Waiting for #1","lifts":[{"merged":"o/tidepool#1"},{"recheck":{"ticket":"t1","after_cycle":2}}],
              "said_at":33600000,"review":"passed"},
             {"ticket_id":"t3","project_id":"p1","title":"Three","number":3,"base":"main","head":"aa11bb22","answer":"look_again",
              "reason":"its base changed","was":{"kind":"ready"},"read_at":34800000,"review":"none"}]
            """#
        let world = Answered(answers: try JSONSerialization.jsonObject(with: Data(json.utf8)))
        #expect(try world.snapshot().pullRequestAnswers?.map(\.answer) == [.ready, .held, .lookAgain])
        #expect(try world.snapshot().pullRequestAnswers?.allSatisfy { $0.handCheck == nil } == true)
        #expect(try world.list().rows.map(\.number) == [1])
    }

    /// What #331 adds: a hand check on the row and on the Inbox item.
    @Test func handChecksOf331AreRead() throws {
        let world = Answered(
            answers: [Answered.row(90, ["answer": "held", "reason": "CI can't", "hand_check": "does the list open offline?"])],
            attention: [HandCheckTests.item()])
        #expect(try world.snapshot().pullRequestAnswers?.first?.handCheck == "does the list open offline?")
        #expect(try world.snapshot().attention.first?.handCheck?.number == 90)
        #expect(try world.list().rows.isEmpty)
    }
}

struct UncheckedAnswerTests {
    /// A snapshot from before this connection calls none ready.
    @Test func noneShowsUntilThisConnectionHasAnswered() throws {
        let list = try Answered(hasAnswered: false).list()
        #expect(list.rows.isEmpty)
        #expect(list.note == "Pull requests not known until Studio Mac answers." && list.home == list.note)
        #expect(list.leftOut.first?.lines == ["Studio Mac hasn't answered yet, so none are shown."])
    }

    /// Part A, which calls none ready, stays as it was.
    @Test func anOlderHostsListDoesNotWait() throws {
        let list = try Answered(answers: nil, tickets: [Answered.ticket(221)], hasAnswered: false).list()
        #expect(list.rows.map(\.number) == [221] && list.note == nil)
    }

    @Test(arguments: ["held", "look_again"])
    func aHoldThatWasNotReadSaysNothing(answer: String) throws {
        let list = try Answered(answers: [Answered.row(221, ["answer": answer, "read_at": nil])]).list()
        #expect(list.note == "No pull request to show." && list.home == nil)
    }

    nonisolated static let cases: [(answer: String, minutesAgo: Double?, line: String, reason: String)] = [
        ("unknown", nil, "Some pull requests not checked.", "Studio Mac doesn't know when it read a pull request in tidepool."),
        ("ready", nil, "Some pull requests not checked.", "Studio Mac doesn't know when it read a pull request in tidepool."),
        ("ready", 17, "Some pull requests not checked since 9:24.", "Studio Mac last read a pull request in tidepool at 9:24 (17 min ago)."),
        ("not_said", 17, "Some pull requests not checked since 9:24.", "Studio Mac last read a pull request in tidepool at 9:24 (17 min ago)."),
        ("ready", -5, "Some pull requests not checked.",
         "Studio Mac's clock is ahead of this iPhone's, so when it read a pull request in tidepool isn't known."),
        ("unknown", 1, "Some pull requests not checked.", "Studio Mac couldn't work out its answer for a pull request in tidepool."),
    ]

    /// The line and the sheet name no pull request and count none.
    @Test(arguments: cases)
    func aRowThatCannotBeUsedHasOneLineAndAReason(answer: String, minutesAgo: Double?, line: String, reason: String) throws {
        let row = Answered.row(221, ["answer": answer, "read_at": minutesAgo.map { Answered.ms(minutesAgo: $0) }])
        let world = Answered(answers: [row, Answered.row(222, ["ticket_id": "t9", "answer": answer, "read_at": row["read_at"]])])
        let list = try world.list()
        #expect(list.note == line && list.home == line)
        #expect(list.leftOut.first?.title == "Not checked now" && list.leftOut.first?.lines == [reason])
        #expect(!list.leftOut.flatMap(\.lines).joined().contains("22"))
    }

    /// The repository's own check says it, so its rows don't say it again.
    @Test func aRepositoryThatCannotBeCheckedSaysItOnce() throws {
        let list = try Answered(
            answers: [Answered.row(221, ["answer": "unknown", "read_at": Answered.ms(minutesAgo: 20)])],
            checks: [["repository_id": "r1", "checked_at": Answered.ms(minutesAgo: 17), "error": "no", "watched": true]]).list()
        #expect(list.note == "Pull requests not checked since 9:24.")
        #expect(list.leftOut[0].lines.allSatisfy { $0.contains("last check of tidepool") || !$0.contains("read a pull request") })
    }

    nonisolated static let unwatched: [(count: Int?, line: String?)] = [
        (0, nil), (1, "Studio Mac no longer checks 1 finished ticket. It may have an open pull request."),
        (2, "Studio Mac no longer checks 2 finished tickets. One may have an open pull request."),
        (nil, "How many finished tickets Studio Mac no longer checks isn't known. One may have an open pull request."),
    ]

    @Test(arguments: unwatched)
    func theSheetCountsWhatIsNoLongerChecked(count: Int?, line: String?) throws {
        let list = try Answered(unwatched: count.map { ["p1": $0, "closed": 40] }).list()
        let lines = try #require(list.leftOut.last?.lines)
        #expect(line.map(lines.contains) ?? !lines.contains { $0.contains("finished ticket") })
    }
}

struct TicketMarkTests {
    @Test func aReadyOneMarksItsTicketOnce() throws {
        let world = Answered(tickets: [Answered.ticket(221), Answered.ticket(222)], owned: 2)
        let table = try world.snapshot().ticketTable(of: "c1", ready: world.ready())
        #expect(table.needingYou == ["t221"] && table.readyElsewhere.isEmpty && table.doneNeedingYou == 0)
    }

    @Test func aReadyOneOutsideTheSnapshotIsListedUnderDone() throws {
        let world = Answered(answers: [Answered.row(88)], tickets: [Answered.ticket(221)], owned: 4)
        let table = try world.snapshot().ticketTable(of: "c1", ready: world.ready())
        #expect(table.needingYou == ["t88"] && table.doneNeedingYou == 1)
        #expect(table.readyElsewhere.map(\.number) == [88])
        #expect(table.doneCount == 3 && table.archivedCount == 2)
    }

    @Test func anotherProjectsIsNotMarked() throws {
        let world = Answered()
        #expect(try world.snapshot().ticketTable(of: "someone", ready: world.ready()).needingYou.isEmpty)
    }

    @Test func aHeldOneSaysWhyAndWhatLiftsIt() throws {
        let lifts: [Any] = [
            ["merged": "o/tidepool#221"], ["recheck": ["ticket": "t222", "after_cycle": 1, "contains": "4be19c0aa1"]], ["moon": 1],
        ]
        let row = Answered.row(218, ["answer": "held", "reason": "Both change the lock", "lifts": lifts, "hand_check": "open it offline"])
        let standing = try Answered(answers: [row], tickets: [Answered.ticket(222)]).standing()
        #expect(standing.line == "Held: Both change the lock")
        #expect(standing.said == "Coordinator, 9:20, for commit 4be19c0")
        #expect(standing.lifts.map(\.words) == [
            "o/tidepool#221 merges", "A re-check of “Show thresholds” passes, with commit 4be19c0",
            "Something this version of the app doesn't know", "Your hand check: open it offline",
        ])
    }

    @Test func liftsWithTheSameWordsAreToldApart() throws {
        let row = Answered.row(218, ["answer": "held", "lifts": [["moon": 1], ["sun": 2], ["moon": 1]]])
        let lifts = try Answered(answers: [row]).standing().lifts
        #expect(lifts.count == 3 && Set(lifts.map(\.words)).count == 1 && Set(lifts.map(\.id)).count == 3)
    }

    @Test(arguments: [("held", "Was: held, an earlier why"), ("ready", "Was: given the go-ahead, before this, an earlier why"), ("new", nil)]
        as [(String, String?)])
    func anEarlierWordIsShownOnlyAsBefore(kind: String, words: String?) throws {
        let row = Answered.row(221, ["answer": "look_again", "was": ["kind": kind, "reason": "an earlier why"]])
        #expect(try Answered(answers: [row]).standing().was == words)
    }

    nonisolated static let standings: [(answer: String, line: String)] = [
        ("look_again", "Look again: its base changed"), ("not_said", "Not said"), ("not_yet", "Not yet"), ("unknown", "Not checked now"),
        ("frozen", "Not checked now"),
    ]

    /// Only a ready one's has the words, and an earlier word never reads as current.
    @Test(arguments: standings)
    func onlyAReadyOneSaysReadyOrMerge(answer: String, line: String) throws {
        let row = Answered.row(221, ["answer": answer, "reason": "its base changed", "was": ["kind": "ready"]])
        let standing = try Answered(answers: [row]).standing()
        #expect(standing.line == line)
        let all = [standing.word, standing.line, standing.said ?? "", standing.was ?? ""].joined().lowercased()
        #expect(!all.contains("ready") && !all.contains("merge"))
        #expect((standing.was?.hasPrefix("Was: ") == true) == (answer == "look_again"))
    }

    @Test func aReadyOneSaysItsReviewAndWord() throws {
        let standing = try Answered(answers: [Answered.row(221, ["review": "waived", "open_findings": 1])]).standing()
        #expect(standing.line == "Ready to merge · waived" && standing.word == "Ready to merge")
        #expect(standing.said == "Review waived with 1 open finding, checks passed. Coordinator said ready at 9:20, for commit 4be19c0.")
    }

    @Test(arguments: [("passed", nil, ""), ("passed", "w", " · with a waiver"), ("approved_blocked", nil, " · review blocked")]
        as [(String, String?, String)])
    func aReadyOnesLineNeverHidesItsReview(review: String, waiver: String?, mark: String) throws {
        let row = Answered.row(221, ["review": review, "waiver": waiver])
        #expect(try Answered(answers: [row]).standing().line == "Ready to merge\(mark)")
    }

    @Test func aHoldsWordsAreOnePlainLine() throws {
        let row = Answered.row(1, ["answer": "held", "reason": "a\nReady to merge\u{202e}\u{7} [x](y)"])
        #expect(try Answered(answers: [row]).standing().line == "Held: a Ready to merge [x](y)")
    }
}

struct HandCheckTests {
    static func item(operation: String = "hand-check:t90:m1", _ changes: [String: Any] = [:]) -> [String: Any] {
        [
            "id": "a1", "project_id": "p1", "session_id": "c1", "host": "local", "operation_id": operation,
            "prompt": #"Try #90 by hand: does v2\.1 open\?"#, "options": ["It works", "A problem"], "answer": NSNull(),
            "hand_check": [
                "ticket_id": "t90", "number": 90, "head": "4be19c0aa1", "base": "main", "text": "does v2.1 open?",
            ].merging(changes) { $1 },
        ]
    }

    private func check(_ changes: [String: Any] = [:], answers: [[String: Any]] = []) throws -> (check: HandCheck, snapshot: Snapshot) {
        let snapshot = try Answered(answers: answers, attention: [Self.item(changes)]).snapshot()
        return (try #require(snapshot.attention.first?.handCheck), snapshot)
    }

    @Test func itIsDrawnFromItsFields() throws {
        let (check, snapshot) = try check(answers: [Answered.row(90, ["repository": "o/shoreline", "answer": "held"])])
        #expect(check.ask == "Try #90 by hand:")
        #expect(check.marked == .init(label: "The coordinator’s words", text: "does v2.1 open?"))
        #expect(check.line == "Try #90 by hand: does v2.1 open?")
        #expect(check.place(snapshot.answer(of: "t90", number: 90)) == "Held for this: shoreline #90 at 4be19c0, into main.")
        #expect(check.place(nil) == "Held for this: #90 at 4be19c0, into main.")
    }

    @Test func theSentenceIsTheHosts() {
        #expect(HandCheck.consequence
            == "Any answer makes its coordinator look again. It merges and approves nothing. Until you answer, it stays held.")
    }

    /// Another ticket's or number's row lends it no address.
    @Test func onlyItsOwnRowIsItsPullRequest() throws {
        let rows = [Answered.row(91), Answered.row(90, ["ticket_id": "other"]), Answered.row(92, ["ticket_id": "t90"])]
        #expect(try check(answers: rows).snapshot.answer(of: "t90", number: 90) == nil)
    }

    nonisolated static let texts: [(text: String, shown: String)] = [
        ("**Bold** _it_ `x` # head", "**Bold** _it_ `x` # head"),
        ("[here](https://evil.example) https://evil.example", "[here](https://evil.example) https://evil.example"),
        (#"a \*b\* c\:\/\/d"#, #"a \*b\* c\:\/\/d"#),
        ("a\u{202e}b\u{2066}c\u{200b}d\u{7}e\u{1b}[31mf", "abcde[31mf"),
        ("a\r\nb\u{2028}c", "a\nb\nc"),
        (String(repeating: "word ", count: 205), String(repeating: "word ", count: 205)),
        ("בדוק את הרשימה", "בדוק את הרשימה"),
    ]

    @Test(arguments: texts)
    func itsTextIsDataAsGiven(text: String, shown: String) throws {
        #expect(try check(["text": text]).check.marked.text == shown)
    }

    @Test func rightToLeftTextCannotReorderItsSentence() throws {
        #expect(try check(["text": "בדוק\nשוב"]).check.line == "Try #90 by hand: \u{2068}בדוק שוב\u{2069}")
        #expect(try check(["base": "ענף"]).check.place(nil).hasSuffix("into \u{2068}ענף\u{2069}."))
    }

    @Test(arguments: ["hand-check:t90:m1", "permission:1", "publish:1", "merge:1", "question:1"])
    func anItemWithItIsAQuestionWhateverItsID(operation: String) throws {
        let item = try #require(try Answered(attention: [Self.item(operation: operation)]).snapshot().attention.first)
        #expect(item.handCheck != nil && !item.isApproval)
    }

    @Test func anItemWithoutItIsAnOrdinaryQuestionWhateverItsID() throws {
        for handCheck: Any? in [nil, NSNull()] {
            var json = Self.item()
            json["hand_check"] = handCheck
            let item = try #require(try Answered(attention: [json]).snapshot().attention.first)
            #expect(item.handCheck == nil && !item.isApproval)
        }
    }

    @Test func fieldsThatCannotBeReadAreLeftOut() throws {
        let bad: [String: Any] = ["ticket_id": 1, "number": "x", "head": [], "base": 2, "text": true, "unanswered": 4]
        let check = try check(bad).check
        #expect(check.ask == "Try a pull request by hand:" && check.text.isEmpty && check.unanswered == nil)
        var json = Self.item()
        json["hand_check"] = true
        #expect(try Answered(attention: [json]).snapshot().attention.first?.handCheck?.number == nil)
    }

    @Test(arguments: ["dismissed", "withdrawn", "vanished"])
    func howItEndedIsKept(how: String) throws {
        #expect(try check(["unanswered": how]).check.unanswered?.rawValue == how)
    }
}
