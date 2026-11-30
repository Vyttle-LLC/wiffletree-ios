import SwiftUI
import Synchronization
import Testing
import UIKit
import WiffletreeDesignSystem
import WiffletreeKit
@testable import Wiffletree

@MainActor
private func eventually(_ condition: () -> Bool) async throws {
    for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    #expect(condition())
}

/// A host's clock and its sleepers, which the test lets pass.
private final class Passing: Sendable {
    private let shared = Mutex<(minutes: Double, waiting: [CheckedContinuation<Void, Never>], asked: [Duration])>((0, [], []))

    var asked: [Duration] { shared.withLock { $0.asked } }
    func now() -> Date { shared.withLock { ReadyWorld.now.addingTimeInterval($0.minutes * 60) } }

    @Sendable func sleep(_ duration: Duration) async throws {
        await withCheckedContinuation { continuation in
            shared.withLock {
                $0.asked.append(duration)
                $0.waiting.append(continuation)
            }
        }
    }

    func pass(minutes: Double) {
        let waiting = shared.withLock { shared in
            shared.minutes += minutes
            defer { shared.waiting = [] }
            return shared.waiting
        }
        waiting.forEach { $0.resume() }
    }
}

/// Made-up snapshots of a host that sends its answers.
@MainActor
enum ReadyWorld {
    nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)
    nonisolated static func ms(minutesAgo: Double) -> Int { Int((now.timeIntervalSince1970 - minutesAgo * 60) * 1000) }

    static func answer(_ number: Int, _ answer: String = "ready", project: String = "p", _ more: [String: Any] = [:]) -> [String: Any] {
        [
            "ticketId": "t\(number)", "projectId": project, "title": "Show thresholds on the station page", "repository": "harbor-labs/tidepool",
            "number": number, "base": "main", "head": "4be19c0aa1", "url": "https://github.com/harbor-labs/tidepool/pull/\(number)",
            "answer": answer, "saidAt": ms(minutesAgo: 21), "readAt": ms(minutesAgo: 1), "review": "passed",
        ].merging(more) { $1 }
    }

    static func ticket(_ number: Int, title: String = "Show thresholds on the station page") -> [String: Any] {
        [
            "id": "t\(number)", "coordinatorId": "s", "repositoryId": "r", "title": title, "brief": "", "branch": "tide/\(number)",
            "state": "passed", "verification": ["cycle": 1, "maxRounds": 3, "outcome": "passed", "rounds": []],
            "pullRequest": [
                "number": number, "url": "https://github.com/harbor-labs/tidepool/pull/\(number)", "state": "open", "draft": false,
                "base": "main", "mergeState": "clean", "checks": "success",
            ],
        ]
    }

    static func handCheck(text: String = "does the list open offline?", operation: String = "hand-check:t90:m", more: [String: Any] = [:])
        -> [String: Any] {
        [
            "id": "h", "projectId": "p", "sessionId": "s", "operationId": operation,
            "prompt": #"Try #90 by hand: ESCAPED\.TEXT\#n\#nHeld for this: harbor\-labs\/tidepool"#, "options": ["It works", "A problem"],
            "handCheck": ["ticketId": "t90", "number": 90, "head": "4be19c0aa1", "base": "main", "text": text].merging(more) { $1 },
        ]
    }

    static func question(_ operation: String = "question:1") -> [String: Any] {
        ["id": "q", "projectId": "p", "sessionId": "s", "operationId": operation, "prompt": "Which tiles?\n\nContext", "options": []]
    }

    static func publish() -> [String: Any] {
        ["id": "u", "projectId": "p", "sessionId": "s", "operationId": "publish:1", "prompt": "Publish?", "options": []]
    }

    static func snapshot(_ answers: [[String: Any]]?, attention: [[String: Any]] = [], tickets: [[String: Any]] = [], owned: Int? = nil) throws
        -> Snapshot {
        var json: [String: Any] = [
            "projects": [["id": "p", "name": "Tide alerts"], ["id": "q", "name": "Station map"]],
            "sessions": [["s", "p"], ["s2", "q"]].map {
                ["id": $0[0], "projectId": $0[1], "name": "c", "role": "project_orchestrator", "provider": "claude", "status": "ready"]
            },
            "repositories": [["id": "r", "name": "tidepool", "base": "origin/main"]],
            "attention": attention, "tickets": tickets, "pullRequestsUnwatched": ["p": 2],
            "pullRequestChecks": [["repositoryId": "r", "checkedAt": ms(minutesAgo: 1), "watched": true]],
        ]
        json["pullRequestAnswers"] = answers
        json["ticketsOwned"] = owned.map { ["s": $0] }
        return try JSONDecoder().decode(Snapshot.self, from: JSONSerialization.data(withJSONObject: json))
    }

    static func connected(_ connection: FakeConnection, level: AccessLevel = .control) async throws -> LiveHost {
        let host = LiveHost(id: .demo, paired: nil, lastSeen: nil, connect: { connection }, now: { now })
        connection.yield(.connected(address: HostAddress(host: "studio.local"), level: level))
        try await eventually { host.snapshot != nil && host.isConnected }
        return host
    }

    static func host(_ snapshot: Snapshot, level: AccessLevel = .control) async throws -> LiveHost {
        try await connected(FakeConnection(snapshot: snapshot), level: level)
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ReadyCountTests {
    /// The same number everywhere (design call 29), whatever is beside it.
    @Test func aReadyOneCountsOnceEverywhereAndNothingElseDoes() async throws {
        let others = ["held", "look_again", "not_said", "not_yet", "unknown", "new"].enumerated().map { index, answer in
            ReadyWorld.answer(300 + index, answer)
        }
        let host = try await ReadyWorld.host(try ReadyWorld.snapshot(
            [ReadyWorld.answer(221), ReadyWorld.answer(88, project: "q")] + others, attention: [ReadyWorld.publish()],
            tickets: [221, 300, 301, 302].map { ReadyWorld.ticket($0) }))
        let snapshot = try #require(host.snapshot)
        #expect(host.ready.count == 2)
        #expect(host.needYouCount == 3)
        #expect(host.inboxCount == 3)
        #expect(host.openAttentionCount == 1)
        #expect(snapshot.overview(of: "p", ready: host.ready)?.needYouCount == 2)
        #expect(snapshot.overview(of: "q", ready: host.ready)?.needYouCount == 1)
        #expect(snapshot.overview(of: "q", ready: host.ready)?.summary == "Ready to merge · #88")
        #expect(snapshot.ticketTable(of: "s", ready: host.ready).needingYou == ["t221"])
        #expect(snapshot.needsYouSummary(ready: host.ready) == "2 pull requests are ready to merge, and a publish waits for your approval.")
        #expect(HumanMerges(host: host, now: { ReadyWorld.now }).list.rows.map(\.number) == [221, 88])
    }

    @Test func withoutReadyOnesNothingCounts() async throws {
        let host = try await ReadyWorld.host(try ReadyWorld.snapshot([ReadyWorld.answer(1, "held")], tickets: [ReadyWorld.ticket(1)]))
        let snapshot = try #require(host.snapshot)
        #expect(host.inboxCount == 0 && host.needYouCount == 0)
        #expect(snapshot.needsYouSummary(ready: host.ready) == "")
        #expect(snapshot.overview(of: "p", ready: host.ready)?.needYouCount == 0)
        #expect(snapshot.overview(of: "p", ready: host.ready)?.summary.contains("Ready to merge") == false)
    }

    @Test func homesSentenceJoinsThreeParts() async throws {
        let host = try await ReadyWorld.host(try ReadyWorld.snapshot(
            [ReadyWorld.answer(221)], attention: [ReadyWorld.question(), ReadyWorld.publish()]))
        #expect(host.snapshot?.needsYouSummary(ready: host.ready)
            == "A pull request is ready to merge, Tide alerts asks “Which tiles?”, and a publish waits for your approval.")
    }

    @Test func itLeavesEveryCountWhenItIsMerged() async throws {
        let connection = FakeConnection(snapshot: try ReadyWorld.snapshot([ReadyWorld.answer(221)]))
        let host = try await ReadyWorld.connected(connection)
        #expect(host.inboxCount == 1)
        connection.set(try ReadyWorld.snapshot([]))
        connection.yield(.state)
        try await eventually { host.inboxCount == 0 }
        #expect(host.ready.count == 0)
    }

    @Test func itLeavesEveryCountWhileDisconnected() async throws {
        let connection = FakeConnection(snapshot: try ReadyWorld.snapshot([ReadyWorld.answer(221)]))
        let host = try await ReadyWorld.connected(connection)
        connection.yield(.waiting(attempt: 1, error: .closed))
        try await eventually { !host.isConnected }
        #expect(host.inboxCount == 0 && host.needYouCount == 0)
        #expect(HumanMerges(host: host, now: { ReadyWorld.now }).list.rows.isEmpty)
    }

    /// Opening it on GitHub is only noted.
    @Test func openingItChangesNothing() async throws {
        let host = try await ReadyWorld.host(try ReadyWorld.snapshot([ReadyWorld.answer(221)]))
        let merges = HumanMerges(host: host, now: { ReadyWorld.now })
        let row = try #require(merges.list.rows.first)
        #expect(merges.openedText(row) == nil)
        merges.noteOpened(row)
        #expect(merges.openedText(row)?.hasPrefix("Opened ") == true)
        #expect(merges.list.rows == [row] && host.inboxCount == 1)
        #expect(merges.asOf != nil)
        merges.host = try await ReadyWorld.host(try ReadyWorld.snapshot([ReadyWorld.answer(221)]))
        #expect(merges.openedText(row) == nil)
    }

    /// Time passing is no change to see, so what shows a count is told when a read is too old.
    @Test func everyCountIsToldWhenAReadGrowsTooOld() async throws {
        let connection = FakeConnection(snapshot: try ReadyWorld.snapshot([
            ReadyWorld.answer(221), ReadyWorld.answer(88, "ready", project: "q", ["readAt": ReadyWorld.ms(minutesAgo: 4)]),
        ]))
        let passing = Passing()
        let host = LiveHost(
            id: .demo, paired: nil, lastSeen: nil, connect: { connection }, now: { passing.now() }, sleep: passing.sleep)
        connection.yield(.connected(address: HostAddress(host: "studio.local"), level: .control))
        try await eventually { host.ready.count == 2 && passing.asked.count == 1 }
        let sixMinutes: Double = 360
        let expected: [Duration] = [.seconds(sixMinutes + 0.1)]
        #expect(passing.asked == expected)

        let told = Mutex(false)
        withObservationTracking { _ = host.inboxCount } onChange: { told.withLock { $0 = true } }
        passing.pass(minutes: 6.01)
        try await eventually { told.withLock { $0 } }
        #expect(host.inboxCount == 1)
        try await eventually { passing.asked.count == 2 }
        passing.pass(minutes: 4)
        try await eventually { host.inboxCount == 0 }
    }

    @Test func aReadyOneWhoseTicketIsFinishedIsMarkedToo() async throws {
        let host = try await ReadyWorld.host(try ReadyWorld.snapshot([ReadyWorld.answer(88)], tickets: [ReadyWorld.ticket(221)], owned: 5))
        let table = try #require(host.snapshot?.ticketTable(of: "s", ready: host.ready))
        #expect(table.needingYou == ["t88"])
        #expect(table.doneNeedingYou == 1)
        #expect(table.archivedCount == 3)
    }

    /// A host before v0.27.0 counts nothing, as before.
    @Test func anOlderHostCountsNothing() async throws {
        let host = try await ReadyWorld.host(try ReadyWorld.snapshot(nil, tickets: [ReadyWorld.ticket(221)]))
        let merges = HumanMerges(host: host, now: { ReadyWorld.now })
        #expect(merges.list.rows.count == 1 && merges.list.title == "Only you can merge")
        #expect(host.inboxCount == 0)
        #expect(merges.standing(of: try #require(host.snapshot?.tickets.first)) == nil)
    }
}

/// A host that answers each snapshot only when the test says what with.
private final class Asked: HostConnection {
    let events: AsyncStream<HostEvent>
    let states: AsyncStream<ConnectionState>
    private let stateSink: AsyncStream<ConnectionState>.Continuation
    private let eventSink: AsyncStream<HostEvent>.Continuation
    private let waiting = Mutex<[CheckedContinuation<Snapshot, any Error>]>([])

    init() {
        (events, eventSink) = AsyncStream.makeStream()
        (states, stateSink) = AsyncStream.makeStream()
    }

    var count: Int { waiting.withLock { $0.count } }
    func connect() { stateSink.yield(.connected(address: HostAddress(host: "studio.local"), level: .control)) }
    func drop() { stateSink.yield(.waiting(attempt: 1, error: .closed)) }

    func change() { eventSink.yield(HostEvent(cursor: Cursor(epoch: "test", seq: 1), kind: .state)) }

    /// Answers the request asked first of those that wait; nil fails it.
    func answer(_ snapshot: Snapshot?, failure: any Error = ConnectionError.closed) {
        let first = waiting.withLock { $0.removeFirst() }
        if let snapshot { first.resume(returning: snapshot) } else { first.resume(throwing: failure) }
    }

    func request<Command: HostCommand>(_ command: Command) async throws -> Command.Reply {
        try await withCheckedThrowingContinuation { continuation in waiting.withLock { $0.append(continuation) } } as! Command.Reply
    }

    func close() {
        stateSink.finish()
        waiting.withLock { waiting in
            defer { waiting = [] }
            return waiting
        }.forEach { $0.resume(throwing: ConnectionError.closed) }
    }
}

/// Nothing is ready from before this connection: a hold may have been set while it was down.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ReconnectTests {
    @MainActor
    private final class Setup {
        let asked = Asked()
        let passing = Passing()
        let host: LiveHost
        let merges: HumanMerges
        let ready: Snapshot
        let held: Snapshot

        init() throws {
            let (asked, passing) = (asked, passing)
            host = LiveHost(
                id: .demo, paired: nil, lastSeen: nil, connect: { asked }, now: { passing.now() }, sleep: passing.sleep)
            merges = HumanMerges(host: host, now: { passing.now() })
            ready = try ReadyWorld.snapshot([ReadyWorld.answer(221)], tickets: [ReadyWorld.ticket(221)])
            held = try ReadyWorld.snapshot([ReadyWorld.answer(221, "held")], tickets: [ReadyWorld.ticket(221)])
        }

        func connectReady() async throws {
            asked.connect()
            try await eventually { self.asked.count == 1 }
            asked.answer(ready)
            try await eventually { self.host.inboxCount == 1 }
        }

        func drop() async throws {
            asked.drop()
            try await eventually { !self.host.isConnected }
        }

        func reconnect() async throws {
            asked.connect()
            try await eventually { self.host.isConnected && self.asked.count > 0 }
        }

        func nothingIsReady(_ location: SourceLocation = #_sourceLocation) {
            #expect(host.ready.count == 0, sourceLocation: location)
            #expect(host.inboxCount == 0, sourceLocation: location)
            #expect(host.needYouCount == 0, sourceLocation: location)
            #expect(merges.list.rows.isEmpty, sourceLocation: location)
            let kind = host.snapshot?.tickets.first.flatMap(merges.standing)?.kind
            #expect(kind != .ready, sourceLocation: location)
        }
    }

    @Test func nothingIsReadyUntilTheNewConnectionAnswers() async throws {
        let setup = try Setup()
        try await setup.connectReady()
        try await setup.drop()
        setup.nothingIsReady()
        try await setup.reconnect()
        setup.nothingIsReady()
        #expect(setup.merges.list.note == "Pull requests not known until Demo Mac answers.")
        setup.asked.answer(setup.ready)
        try await eventually { setup.host.inboxCount == 1 }
        #expect(setup.merges.list.rows.count == 1)
    }

    /// Dropped, reconnected, the request failed, then answered: the hold set in between never
    /// shows as ready.
    @Test func aFailedRequestIsTriedAgainAndAHoldNeverShowsReady() async throws {
        let setup = try Setup()
        try await setup.connectReady()
        try await setup.drop()
        try await setup.reconnect()
        let before = setup.passing.asked.count
        for delay: Duration in [.milliseconds(500), .seconds(1), .seconds(2)] {
            setup.asked.answer(nil)
            try await eventually { setup.passing.asked.last == delay }
            setup.nothingIsReady()
            #expect(setup.asked.count == 0)
            setup.passing.pass(minutes: 0)
            try await eventually { setup.asked.count == 1 }
            setup.nothingIsReady()
        }
        #expect(setup.passing.asked.count == before + 3)
        setup.asked.answer(setup.held)
        try await eventually { setup.host.hasAnswered }
        setup.nothingIsReady()
        #expect(setup.merges.standing(of: try #require(setup.host.snapshot?.tickets.first))?.kind == .held)
    }

    /// The answer to a request from before the drop arrives after the reconnect.
    @Test func anAnswerAskedForBeforeTheDropIsNotThisConnections() async throws {
        let setup = try Setup()
        setup.asked.connect()
        try await eventually { setup.asked.count == 1 }
        try await setup.drop()
        try await setup.reconnect()
        setup.asked.answer(setup.ready)
        try await eventually { setup.host.snapshot != nil && setup.asked.count == 1 }
        setup.nothingIsReady()
        setup.asked.answer(setup.held)
        try await eventually { setup.host.hasAnswered }
        setup.nothingIsReady()
    }

    /// A reconnect asks while the old request is still failing, which must not lose its turn.
    @Test func aRequestThatFailsLateDoesNotSwallowTheNext() async throws {
        let setup = try Setup()
        setup.asked.connect()
        try await eventually { setup.asked.count == 1 }
        try await setup.drop()
        try await setup.reconnect()
        setup.asked.answer(nil)
        try await eventually { setup.asked.count == 1 }
        #expect(setup.passing.asked.isEmpty)
    }

    /// Asking again would download the same, without end.
    @Test(arguments: [ConnectionError.unexpectedMessage("the reply to snapshot"), .commandFailed("No")])
    func anAnswerThatCannotBeUsedIsNotAskedForAgainByItself(failure: ConnectionError) async throws {
        let setup = try Setup()
        setup.asked.connect()
        try await eventually { setup.asked.count == 1 }
        setup.asked.answer(nil, failure: failure)
        try await Task.sleep(for: .milliseconds(60))
        #expect(setup.passing.asked.isEmpty && setup.asked.count == 0)
        // The next change asks, and so does a shown screen's minute.
        setup.asked.change()
        try await eventually { setup.asked.count == 1 }
        setup.asked.answer(nil, failure: failure)
        try await Task.sleep(for: .milliseconds(60))
        #expect(setup.passing.asked.isEmpty && setup.asked.count == 0)
        setup.host.refresh()
        try await eventually { setup.asked.count == 1 }
        setup.asked.answer(setup.ready)
        try await eventually { setup.host.inboxCount == 1 }
    }

    @Test(arguments: [ConnectionError.closed, .notConnected, .timedOut])
    func aRequestWithNoAnswerIsTriedAgain(failure: ConnectionError) async throws {
        let setup = try Setup()
        setup.asked.connect()
        try await eventually { setup.asked.count == 1 }
        setup.asked.answer(nil, failure: failure)
        try await eventually { setup.passing.asked == [.milliseconds(500)] }
        setup.passing.pass(minutes: 0)
        try await eventually { setup.asked.count == 1 }
    }

    @Test func nothingIsTriedAgainWhileDisconnectedOrStopped() async throws {
        for stops in [false, true] {
            let setup = try Setup()
            setup.asked.connect()
            try await eventually { setup.asked.count == 1 }
            if stops {
                setup.asked.answer(nil)
                try await eventually { setup.passing.asked.count == 1 }
                setup.host.stop()
            } else {
                try await setup.drop()
                setup.asked.answer(nil)
            }
            try await Task.sleep(for: .milliseconds(60))
            setup.passing.pass(minutes: 0)
            try await Task.sleep(for: .milliseconds(60))
            #expect(setup.asked.count == 0)
            #expect(setup.passing.asked.count == (stops ? 1 : 0))
        }
    }
}

/// The tickets sheet and a ticket's page say the host's answers, which age.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct TicketScreensRefreshTests {
    @Test(arguments: [true, false])
    func theSnapshotIsTakenAgainEachMinuteWhileOneShows(sheet: Bool) async throws {
        let asked = Asked()
        let host = LiveHost(id: .demo, paired: nil, lastSeen: nil, connect: { asked }, now: { ReadyWorld.now })
        let passing = Passing()
        let merges = HumanMerges(host: host, now: { ReadyWorld.now }, sleep: passing.sleep)
        let snapshot = try ReadyWorld.snapshot([ReadyWorld.answer(221)], tickets: [ReadyWorld.ticket(221)])
        asked.connect()
        try await eventually { asked.count == 1 }
        asked.answer(snapshot)
        try await eventually { host.hasAnswered }
        merges.isActive = true
        try await eventually { asked.count == 1 }
        asked.answer(snapshot)
        try await Task.sleep(for: .milliseconds(60))
        #expect(passing.asked.isEmpty)

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let view = Group {
            if sheet { TicketsSheet(coordinatorID: "s") } else { NavigationStack { TicketDetailView(ticketID: "t221") } }
        }
        window.rootViewController = UIHostingController(rootView: view.environment(host).environment(merges))
        window.makeKeyAndVisible()
        try await eventually { asked.count == 1 && passing.asked.count == 1 }
        asked.answer(snapshot)
        try await Task.sleep(for: .milliseconds(60))
        passing.pass(minutes: 0)
        try await eventually { asked.count == 1 }
        asked.answer(snapshot)

        window.rootViewController = UIViewController()
        window.isHidden = true
        try await Task.sleep(for: .milliseconds(300))
        passing.pass(minutes: 0)
        try await Task.sleep(for: .milliseconds(100))
        #expect(asked.count == 0)
    }

    /// A page pushed in the sheet: the last of them to go ends it.
    @Test func itGoesOnUntilTheLastOneIsGone() async throws {
        let passing = Passing()
        let merges = HumanMerges(host: try await ReadyWorld.host(try ReadyWorld.snapshot([])), sleep: passing.sleep)
        let (sheet, page) = (UUID(), UUID())
        merges.isActive = true
        merges.showsTickets(true, on: sheet)
        merges.showsTickets(true, on: page)
        try await eventually { passing.asked.count == 1 }
        merges.showsTickets(false, on: sheet)
        passing.pass(minutes: 0)
        try await eventually { passing.asked.count == 2 }
        merges.showsTickets(false, on: page)
        passing.pass(minutes: 0)
        try await Task.sleep(for: .milliseconds(60))
        #expect(passing.asked.count == 2)
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct HandCheckItemTests {
    private func model(_ item: [String: Any], level: AccessLevel = .control, answers: [[String: Any]] = [ReadyWorld.answer(90, "held")])
        async throws -> InboxModel {
        InboxModel(host: try await ReadyWorld.host(try ReadyWorld.snapshot(answers, attention: [item]), level: level))
    }

    @Test func itIsDrawnFromItsFieldsAndNeverFromThePrompt() async throws {
        let item = try #require(try await model(ReadyWorld.handCheck()).open.first)
        #expect(item.title == "Try #90 by hand:" && item.detail == nil)
        #expect(item.kindTitle == "Hand check")
        #expect(item.isQuestion)
        #expect(item.canDismiss)
        #expect(item.marked?.text == "does the list open offline?")
        #expect(item.handCheckPlace == "Held for this: tidepool #90 at 4be19c0, into main.")
        #expect(item.handCheckURL?.absoluteString == "https://github.com/harbor-labs/tidepool/pull/90")
    }

    /// Home quotes the text as given, and it counts as any question.
    @Test func homeShowsNoEscapes() async throws {
        let host = try await ReadyWorld.host(try ReadyWorld.snapshot([], attention: [ReadyWorld.handCheck(text: "does v2.1 *open*?")]))
        #expect(host.snapshot?.needsYouSummary(ready: host.ready) == "Tide alerts asks “Try #90 by hand: does v2.1 *open*?”.")
        #expect(host.inboxCount == 1)
        #expect(host.snapshot?.overview(of: "p", ready: host.ready)?.needYouCount == 1)
    }

    @Test func anItemWithoutFieldsIsAnOrdinaryQuestionWhateverItsID() async throws {
        let model = try await model(ReadyWorld.question("hand-check:t90:m"))
        let item = try #require(model.open.first)
        #expect(item.handCheck == nil)
        #expect(item.title == "Which tiles?")
        #expect(item.detail == "Context")
        #expect(item.kindTitle == "Coordinator")
        #expect(item.handCheckPlace == nil)
        #expect(item.handCheckURL == nil)
        #expect(item.marked == nil)
    }

    @Test(arguments: ["http://github.com/o/r/pull/90", "https://evil.example/o/r/pull/90", "https://github.com/o/r/pull/91"])
    func anotherAddressOpensNothing(url: String) async throws {
        let model = try await model(ReadyWorld.handCheck(), answers: [ReadyWorld.answer(90, "held", ["url": url])])
        #expect(try #require(model.open.first).handCheckURL == nil)
    }

    /// The options and own words are sent as any question's, and dismissing is its own command.
    @Test func itsAnswersAreSentAsTheyAre() async throws {
        let connection = FakeConnection(snapshot: try ReadyWorld.snapshot([], attention: [ReadyWorld.handCheck()]))
        let model = InboxModel(host: try await ReadyWorld.connected(connection))
        let item = try #require(model.open.first)
        await model.answer(item, with: "It works")
        await model.answer(item, with: "approved")
        await model.dismiss(item)
        #expect(connection.requested == [
            #"resolve_attention {"answer":"It works","id":"h"}"#, #"resolve_attention {"answer":"approved","id":"h"}"#,
            #"dismiss_attention {"id":"h"}"#,
        ])
    }

    /// The host withdraws one by itself, so one that is gone may not have been answered.
    @Test func oneThatIsGoneMayBeWithdrawn() async throws {
        for (item, words) in [(ReadyWorld.handCheck(), "answered on the Mac or withdrawn"), (ReadyWorld.question(), "answered on the Mac")] {
            let connection = FakeConnection(snapshot: try ReadyWorld.snapshot([], attention: [item]))
            let model = InboxModel(host: try await ReadyWorld.connected(connection))
            #expect(model.open.count == 1)
            connection.set(try ReadyWorld.snapshot([]))
            connection.yield(.state)
            try await eventually { !model.history.isEmpty }
            #expect(model.history.first?.summary.contains("· \(words) ·") == true)
        }
    }

    @Test(arguments: [("dismissed", .dismissed), ("withdrawn", .withdrawn)] as [(String, InboxModel.Decided.Outcome)])
    func oneSettledWithoutAnAnswerIsNotCalledAnswered(how: String, outcome: InboxModel.Decided.Outcome) async throws {
        var item = ReadyWorld.handCheck(more: ["unanswered": how])
        item["answer"] = "Whatever the host wrote"
        let model = try await model(item)
        #expect(model.history.map(\.outcome) == [outcome])
        #expect(model.history.first?.summary.contains("not answered") == true)
        #expect(model.history.first?.item.title == "Try #90 by hand:")
    }
}

/// The real views, laid out in a window.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(3)))
struct ReadyViewTests {
    nonisolated static let widths: [CGFloat] = [375, 402]
    nonisolated static let sizes: [DynamicTypeSize] = [.large, .xxLarge, .accessibility5]
    nonisolated static let texts: [String] = [
        "**Bold** [here](https://evil.example) https://evil.example", #"a\.b \*c\*"#, String(repeating: "word ", count: 205),
        "בדוק את הרשימה במצב לא מקוון",
    ]

    private func card(_ text: String, level: AccessLevel = .control) async throws -> some View {
        let snapshot = try ReadyWorld.snapshot([ReadyWorld.answer(90, "held")], attention: [ReadyWorld.handCheck(text: text)])
        let model = InboxModel(host: try await ReadyWorld.host(snapshot, level: level))
        let item = try #require(model.open.first)
        return List { InboxCard(item: item, model: model) }.listStyle(.plain)
    }

    private func rows() async throws -> some View {
        let host = try await ReadyWorld.host(try ReadyWorld.snapshot([
            ReadyWorld.answer(221), ReadyWorld.answer(88, "ready", project: "q", [
                "title": String(repeating: "A long title ", count: 9), "review": "waived", "openFindings": 2,
                "waiver": String(repeating: "Old tiles flash once. ", count: 9),
            ]),
        ]))
        let merges = HumanMerges(host: host, now: { ReadyWorld.now })
        return List { HumanMergeRows(list: merges.list, ask: { _ in }, openedText: { _ in "Opened 9:38" }, showLeftOut: {}) }.listStyle(.plain)
    }

    @Test(arguments: widths, sizes)
    func theRowsAreNeverCut(width: CGFloat, size: DynamicTypeSize) async throws {
        let layouts = try await layouts(try await rows(), width: width, size: size)
        // The heading; each row's title, place, review, word, opened and button; the link.
        #expect(layouts.count == 14)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    @Test(arguments: texts, sizes)
    func aHandCheckIsNeverCut(text: String, size: DynamicTypeSize) async throws {
        let layouts = try await layouts(try await card(text), width: 375, size: size)
        // Header, ask, label, text, place, GitHub, two sentences and two options.
        #expect(layouts.count == 10)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    @Test(arguments: sizes)
    func aTicketsThirdLineAndPageAreNeverCut(size: DynamicTypeSize) async throws {
        let reason = String(repeating: "Both change the sync lock. ", count: 8)
        let host = try await ReadyWorld.host(try ReadyWorld.snapshot(
            [ReadyWorld.answer(218, "held", ["reason": reason, "lifts": [["merged": "harbor-labs/tidepool#221"]]])],
            tickets: [ReadyWorld.ticket(218)]))
        let ticket = try #require(host.snapshot?.tickets.first)
        let standing = try #require(HumanMerges(host: host, now: { ReadyWorld.now }).standing(of: ticket))
        let layouts = try await layouts(
            NavigationStack {
                TidalList {
                    TicketRow(ticket: ticket, needsYou: false, standing: standing)
                    StandingSections(standing: standing)
                }
            }, width: 375, size: size)
        // The row's title, state, pull request and third line; the word, reason and who said it; the lift and its heading.
        #expect(layouts.count == 9)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    nonisolated static let tones: [(answer: String, review: String, waiver: String?, tone: Tone)] = [
        ("ready", "passed", nil, .green), ("ready", "passed", "Typo only", .yellow), ("ready", "waived", nil, .yellow),
        ("ready", "approved_blocked", nil, .yellow), ("held", "passed", nil, .subtle), ("look_again", "passed", nil, .subtle),
        ("not_said", "passed", nil, .subtle), ("not_yet", "passed", nil, .subtle), ("unknown", "passed", nil, .subtle),
    ]

    /// Green only for a ready one whose review left nothing open, in the sheet and on the page.
    @Test(arguments: tones)
    func onlyAReadyOneThatPassedIsGreen(answer: String, review: String, waiver: String?, tone: Tone) async throws {
        var row = ReadyWorld.answer(221, answer, project: "p", ["review": review])
        row["waiver"] = waiver
        let host = try await ReadyWorld.host(try ReadyWorld.snapshot([row], tickets: [ReadyWorld.ticket(221)]))
        let ticket = try #require(host.snapshot?.tickets.first)
        let standing = try #require(HumanMerges(host: host, now: { ReadyWorld.now }).standing(of: ticket))
        #expect(standing.lineTone == tone)
        for view in [AnyView(StandingLine(standing: standing)), AnyView(List { StandingSections(standing: standing) })] {
            let hasGreen = try await drawsGreen(view)
            #expect(hasGreen == (tone == .green))
        }
    }

    @Test func aFinishedOnesTitleIsOnePlainLine() async throws {
        let row = ReadyWorld.answer(88, "ready", ["title": "Export\u{202e} the\nlog\u{7}"])
        let host = try await ReadyWorld.host(try ReadyWorld.snapshot([row]))
        let answer = try #require(host.ready.answers.first)
        let standing = HumanMerges(host: host, now: { ReadyWorld.now }).standing(answer)
        let labels = try await spoken(List { ReadyElsewhereRow(answer: answer, standing: standing) }).map(\.label)
        #expect(labels.contains("Export the log"))
    }

    /// The Inbox as the app shows it: its segment counts the ready ones, and Answered has a hand
    /// check's text.
    @Test func theInboxsSegmentCountsAndAnsweredShowsTheText() async throws {
        var settled = ReadyWorld.handCheck(text: "does the list open offline?", more: ["unanswered": "withdrawn"])
        settled["answer"] = "Withdrawn"
        let host = try await ReadyWorld.host(try ReadyWorld.snapshot(
            [ReadyWorld.answer(221), ReadyWorld.answer(88, project: "q"), ReadyWorld.answer(300, "held")],
            attention: [ReadyWorld.publish(), settled]))
        let merges = HumanMerges(host: host, now: { ReadyWorld.now })
        let view = InboxTab(terminals: Terminals(deviceID: { nil })).environment(host).environment(merges)
        var titles: [String?] = []
        let elements = try await spoken(view) { window in
            let segments = try #require(Self.first(UISegmentedControl.self, in: window))
            titles = (0..<segments.numberOfSegments).map(segments.titleForSegment)
            segments.selectedSegmentIndex = 1
            segments.sendActions(for: .valueChanged)
        }
        #expect(titles == ["Needs you · 3", "Answered"])
        #expect(elements.contains { $0.label == "Try #90 by hand:" })
        let words: [String] = elements.filter { $0.label == "The coordinator’s words" }.map(\.value)
        #expect(words == ["does the list open offline?"])
        #expect(!elements.contains { $0.label.contains("ESCAPED") })
    }

    @Test func voiceOverReadsARowsFactsAndWhereItsButtonLeads() async throws {
        let labels = try await spoken(try await rows()).map(\.label)
        #expect(labels.contains("Review passed, checks passed."))
        #expect(labels.contains { $0.hasPrefix("Coordinator said ready at ") })
        #expect(labels.contains("Open #221 on GitHub"))
        #expect(!labels.contains { $0.hasPrefix("Merge") || $0.contains("Ask coordinator") })
    }

    /// The text is one element under the app's line, so it can't stand for an option or a sentence.
    @Test(arguments: texts + ["It works", HandCheck.consequence])
    func voiceOverSaysWhoseWordsTheTextIs(text: String) async throws {
        let elements = try await spoken(try await card(text))
        let words: [String] = elements.filter { $0.label == "The coordinator’s words" }.map(\.value)
        #expect(words == [text])
        #expect(elements.contains { $0.label == "Try #90 by hand:" })
        #expect(elements.contains { $0.label == HandCheck.consequence })
        #expect(elements.contains { $0.label == HandCheck.dismissal })
        let said: [String] = elements.map(\.label) + elements.map(\.value)
        #expect(!said.contains { $0.contains("ESCAPED") })
        let buttons: [String] = elements.filter(\.isButton).map(\.label)
        let answers: [String] = buttons.filter { $0 != "Open on GitHub" }
        #expect(answers == ["It works", "A problem"])
    }

    @Test func viewOnlyShowsItAndAnswersNothing() async throws {
        let elements = try await spoken(try await card("does it open?", level: .viewOnly))
        #expect(elements.contains { $0.value == "does it open?" })
        #expect(elements.contains { $0.label == "Open on GitHub" })
        let buttons: [String] = elements.filter(\.isButton).map(\.label)
        #expect(buttons.allSatisfy { $0 == "Open on GitHub" })
        #expect(!elements.contains { $0.label == HandCheck.dismissal })
    }

    /// Text on its ground, in both appearances, is told apart enough to read (WCAG 4.5).
    @Test(arguments: [UIUserInterfaceStyle.light, .dark])
    func theColoursOfARowCanBeRead(style: UIUserInterfaceStyle) throws {
        let traits = UITraitCollection(userInterfaceStyle: style)
        func luminance(_ color: Color) -> Double {
            var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            UIColor(color).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
            func linear(_ part: CGFloat) -> Double {
                let part = Double(part)
                if part <= 0.03928 { return part / 12.92 }
                let base: Double = (part + 0.055) / 1.055
                return pow(base, 2.4)
            }
            let red: Double = linear(r) * 0.2126
            let green: Double = linear(g) * 0.7152
            let blue: Double = linear(b) * 0.0722
            return red + green + blue
        }
        for (text, ground) in [(Tidal.green, Tidal.surface), (Tidal.yellow, Tidal.surface), (Tidal.onAccent, Tidal.accent)] {
            let pair: [Double] = [luminance(text), luminance(ground)].sorted()
            let lighter: Double = pair[1] + 0.05
            let darker: Double = pair[0] + 0.05
            let contrast: Double = lighter / darker
            #expect(contrast >= 4.5)
        }
    }

    // MARK: - Support

    private func show(_ view: some View, width: CGFloat, size: DynamicTypeSize) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: 8000)
        window.rootViewController = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
        window.makeKeyAndVisible()
        return window
    }

    private func layouts(_ view: some View, width: CGFloat, size: DynamicTypeSize) async throws -> [Text.Layout] {
        var layouts: [Text.Layout] = []
        let reporting = view.overlayPreferenceValue(Text.LayoutKey.self) { anchored in
            Color.clear.onChange(of: anchored.map(\.layout), initial: true) { _, latest in layouts = latest }
        }
        let window = try show(reporting, width: width, size: size)
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1))
        return layouts
    }

    private static func first<View: UIView>(_ type: View.Type, in view: UIView) -> View? {
        view as? View ?? view.subviews.lazy.compactMap { first(type, in: $0) }.first
    }

    /// Whether any of the view's pixels is nearly the light design's green.
    private func drawsGreen(_ view: some View) async throws -> Bool {
        let window = try show(view, width: 375, size: .accessibility1)
        window.overrideUserInterfaceStyle = .light
        window.frame.size.height = 600
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(700))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let picture = try #require(image.cgImage)
        var pixels = [UInt8](repeating: 0, count: picture.width * picture.height * 4)
        let context = try #require(CGContext(
            data: &pixels, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: picture.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        var (red, green, blue, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        UIColor(Tidal.green).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
            .getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let wanted: [Int] = [red, green, blue].map { Int($0 * 255) }
        return stride(from: 0, to: pixels.count, by: 4).contains { start in
            (0..<3).allSatisfy { abs(Int(pixels[start + $0]) - wanted[$0]) <= 8 }
        }
    }

    /// What VoiceOver finds in the view, in order.
    private func spoken(_ view: some View, after change: (UIWindow) throws -> Void = { _ in }) async throws -> [(label: String, value: String, isButton: Bool)] {
        // SwiftUI makes its accessibility elements only while something reads them.
        let library = try #require(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW))
        let isEnabled = unsafeBitCast(try #require(dlsym(library, "_AXSAutomationEnabled")), to: (@convention(c) () -> Int32).self)
        let setEnabled = unsafeBitCast(try #require(dlsym(library, "_AXSSetAutomationEnabled")), to: (@convention(c) (Int32) -> Void).self)
        let before = isEnabled()
        setEnabled(1)
        let window = try show(view, width: 375, size: .large)
        defer {
            window.isHidden = true
            setEnabled(before)
        }
        try await Task.sleep(for: .seconds(1))
        try change(window)
        try await Task.sleep(for: .milliseconds(500))
        var found: [(label: String, value: String, isButton: Bool)] = []
        func visit(_ object: NSObject) {
            if object.isAccessibilityElement {
                found.append((object.accessibilityLabel ?? "", object.accessibilityValue ?? "", object.accessibilityTraits.contains(.button)))
            } else if let elements = object.accessibilityElements as? [NSObject], !elements.isEmpty {
                elements.forEach(visit)
            } else if let view = object as? UIView {
                view.subviews.forEach(visit)
            }
        }
        visit(window)
        return found
    }
}
