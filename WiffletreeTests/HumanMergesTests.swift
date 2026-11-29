import Foundation
import Synchronization
import Testing
import WiffletreeKit
@testable import Wiffletree

@MainActor
private func eventually(_ condition: () -> Bool) async throws {
    for _ in 0..<200 where !condition() {
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(condition())
}

/// Lets whatever is going to happen happen, before expecting that nothing more did.
@MainActor
private func settle() async throws {
    try await Task.sleep(for: .milliseconds(60))
}

/// A host whose snapshot the test sets, noting what the app asks for.
private final class MergesConnection: HostConnection {
    let events: AsyncStream<HostEvent>
    let states: AsyncStream<ConnectionState>
    private let stateSink: AsyncStream<ConnectionState>.Continuation
    private let eventSink: AsyncStream<HostEvent>.Continuation
    private let shared: Mutex<Shared>

    struct Shared {
        var snapshot: Snapshot
        var send: (@Sendable () async -> Void)?
        var asked: [String] = []
        var sent: [String] = []
    }

    init(snapshot: Snapshot) {
        (events, eventSink) = AsyncStream.makeStream()
        (states, stateSink) = AsyncStream.makeStream()
        shared = Mutex(Shared(snapshot: snapshot))
    }

    /// The type of every command the app sent.
    var asked: [String] { shared.withLock { $0.asked } }
    var snapshots: Int { asked.count { $0 == SnapshotCommand.type } }
    var sent: [String] { shared.withLock { $0.sent } }

    func set(_ change: (inout Shared) -> Void) { shared.withLock { change(&$0) } }
    func yield(_ state: ConnectionState) { stateSink.yield(state) }
    func yield(_ kind: HostEvent.Kind) { eventSink.yield(HostEvent(cursor: Cursor(epoch: "test", seq: 1), kind: kind)) }

    func connect(_ level: AccessLevel = .control) {
        yield(.connected(address: HostAddress(host: "192.168.1.20"), level: level))
    }

    func request<Command: HostCommand>(_ command: Command) async throws -> Command.Reply {
        shared.withLock { $0.asked.append(Command.type) }
        switch command {
        case is SnapshotCommand:
            return shared.withLock { $0.snapshot } as! Command.Reply
        case let command as SendCommand:
            await shared.withLock { $0.send }?()
            shared.withLock { $0.sent.append(command.body) }
            let json = """
                {"id": "\(command.id)", "sequence": 1, "projectId": "p", "recipient": "s", "body": "…", "receipt": "queued", "createdAt": 0}
                """
            return try JSONDecoder().decode(Message.self, from: Data(json.utf8)) as! Command.Reply
        default:
            throw ConnectionError.commandFailed("Not faked")
        }
    }

    func close() {
        stateSink.finish()
        eventSink.finish()
    }
}

/// A clock whose sleepers wait until the test lets a minute pass.
private final class ManualClock: Sendable {
    private let shared = Mutex<(sleepers: [UUID: CheckedContinuation<Void, any Error>], asked: [Duration])>(([:], []))

    var sleepers: Int { shared.withLock { $0.sleepers.count } }
    var asked: [Duration] { shared.withLock { $0.asked } }

    @Sendable func sleep(_ duration: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                shared.withLock {
                    $0.asked.append(duration)
                    $0.sleepers[id] = continuation
                }
                if Task.isCancelled { cancel(id) }
            }
        } onCancel: {
            cancel(id)
        }
    }

    func pass() {
        let waiting = shared.withLock { shared in
            defer { shared.sleepers = [:] }
            return Array(shared.sleepers.values)
        }
        waiting.forEach { $0.resume() }
    }

    private func cancel(_ id: UUID) {
        shared.withLock { $0.sleepers.removeValue(forKey: id) }?.resume(throwing: CancellationError())
    }
}

@MainActor
private final class Setup {
    let connection: MergesConnection
    let host: LiveHost
    let clock = ManualClock()
    let merges: HumanMerges

    init() throws {
        let connection = MergesConnection(snapshot: try Self.snapshot())
        self.connection = connection
        host = LiveHost(id: .demo, paired: nil, lastSeen: nil, connect: { connection })
        merges = HumanMerges(host: host, sleep: clock.sleep)
    }

    func connect(_ level: AccessLevel = .control) async throws {
        connection.connect(level)
        try await eventually { host.snapshot != nil && host.isConnected }
        try await settle()
    }

    func showList() {
        merges.isActive = true
        merges.isInboxOpen = true
        merges.isListChosen = true
    }

    static func snapshot() throws -> Snapshot {
        let json: [String: Any] = [
            "projects": [["id": "p", "name": "Tide alerts"]],
            "sessions": [[
                "id": "s", "projectId": "p", "name": "Tide alerts", "role": "project_orchestrator", "provider": "claude", "status": "ready",
            ]],
            "attention": [],
            "repositories": [["id": "r", "name": "tidepool", "base": "origin/main"]],
            "tickets": [ticket("t1", 221, state: "passed")],
        ]
        return try JSONDecoder().decode(Snapshot.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private static func ticket(_ id: String, _ number: Int, state: String) -> [String: Any] {
        [
            "id": id, "coordinatorId": "s", "repositoryId": "r", "title": "Show thresholds", "brief": "", "branch": "b", "state": state,
            "verification": ["cycle": 1, "maxRounds": 3, "outcome": "passed", "rounds": []],
            "pullRequest": [
                "number": number, "url": "https://github.com/o/tidepool/pull/\(number)", "state": "open", "draft": false, "base": "main",
                "mergeState": "clean", "checks": "success",
            ],
        ]
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SnapshotRefetchTests {
    @Test func openingTheInboxFetchesAgain() async throws {
        let setup = try Setup()
        setup.merges.isActive = true
        try await setup.connect()
        let before = setup.connection.snapshots
        setup.merges.isInboxOpen = true
        try await eventually { setup.connection.snapshots == before + 1 }
        setup.merges.isInboxOpen = false
        try await settle()
        #expect(setup.connection.snapshots == before + 1)
    }

    @Test func returningToTheAppFetchesAgain() async throws {
        let setup = try Setup()
        setup.merges.isActive = true
        try await setup.connect()
        let before = setup.connection.snapshots
        setup.merges.isActive = false
        try await settle()
        #expect(setup.connection.snapshots == before)
        setup.merges.isActive = true
        try await eventually { setup.connection.snapshots == before + 1 }
    }

    @Test func eachMinuteFetchesAgainWhileTheListShows() async throws {
        let setup = try Setup()
        try await setup.connect()
        setup.showList()
        try await settle()
        let before = setup.connection.snapshots
        for minute in 1...3 {
            try await eventually { setup.clock.sleepers == 1 }
            setup.clock.pass()
            try await eventually { setup.connection.snapshots == before + minute }
        }
        #expect(Set(setup.clock.asked) == [.seconds(60)])
    }

    @Test(arguments: ["background", "other tab", "answered", "stopped"])
    func fetchingStopsWhenTheListIsHidden(how: String) async throws {
        let setup = try Setup()
        try await setup.connect()
        setup.showList()
        try await eventually { setup.clock.sleepers == 1 }
        switch how {
        case "background": setup.merges.isActive = false
        case "other tab": setup.merges.isInboxOpen = false
        case "answered": setup.merges.isListChosen = false
        default: setup.merges.stop()
        }
        try await settle()
        let before = setup.connection.snapshots
        #expect(setup.clock.sleepers == 0)
        setup.clock.pass()
        try await settle()
        #expect(setup.connection.snapshots == before)
    }

    @Test func nothingIsFetchedEachMinuteOutsideTheList() async throws {
        let setup = try Setup()
        setup.merges.isActive = true
        setup.merges.isListChosen = true
        try await setup.connect()
        #expect(setup.clock.asked.isEmpty)
    }

    @Test func nothingIsFetchedWhileDisconnected() async throws {
        let setup = try Setup()
        try await setup.connect()
        setup.connection.yield(.waiting(attempt: 1, error: .closed))
        try await eventually { !setup.host.isConnected }
        let before = setup.connection.snapshots
        setup.showList()
        try await eventually { setup.clock.sleepers == 1 }
        setup.clock.pass()
        try await settle()
        #expect(setup.connection.snapshots == before)
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SnapshotOnlyTests {
    /// The archive is too large to read over a phone's link, so nothing but the snapshot is asked for.
    @Test func theListAsksForNothingButTheSnapshot() async throws {
        let setup = try Setup()
        setup.showList()
        try await setup.connect()
        setup.connection.yield(.state)
        try await eventually { setup.clock.sleepers == 1 }
        setup.clock.pass()
        try await settle()
        _ = setup.merges.list
        #expect(Set(setup.connection.asked) == ["snapshot"])
    }

    @Test func aRestartStartsOverUntilTheHostAnswers() async throws {
        let first = MergesConnection(snapshot: try Setup.snapshot())
        let second = MergesConnection(snapshot: try Setup.snapshot())
        var connections = [first, second]
        let host = LiveHost(id: .demo, paired: nil, lastSeen: nil, connect: { connections.removeFirst() })
        let merges = HumanMerges(host: host)
        first.connect()
        try await eventually { merges.list.rows.map(\.number) == [221] }
        host.restart()
        #expect(host.snapshotAt == nil)
        #expect(merges.list.rows.isEmpty && merges.list.home == nil)
        second.connect()
        try await eventually { merges.list.rows.map(\.number) == [221] }
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct AskCoordinatorTests {
    @Test func askingPutsAnUnsentQuestionInTheProjectsChat() async throws {
        let setup = try Setup()
        try await setup.connect()
        let row = try #require(setup.merges.list.rows.first)
        // Its repository was not checked, so the row itself is old; asking still must not send.
        #expect(setup.merges.ask(about: row))
        #expect(setup.host.chat(of: "p").draft == "Is #221 ready for me to merge?")
        try await settle()
        #expect(setup.connection.sent.isEmpty)
    }

    @Test(arguments: ["Half a thought", "Two lines\nof it\n", "  spaced  "])
    func typedTextIsKeptAsItIsBeforeTheQuestion(typed: String) async throws {
        let setup = try Setup()
        try await setup.connect()
        let chat = setup.host.chat(of: "p")
        chat.draft = typed
        let row = try #require(setup.merges.list.rows.first)
        #expect(setup.merges.ask(about: row))
        #expect(chat.draft == "\(typed)\n\nIs #221 ready for me to merge?")
        #expect(setup.merges.ask(about: row))
        #expect(chat.draft == "\(typed)\n\nIs #221 ready for me to merge?")
    }

    @Test func aViewOnlyOrDisconnectedPhoneAsksNothing() async throws {
        let setup = try Setup()
        try await setup.connect(.viewOnly)
        let row = try #require(setup.merges.list.rows.first)
        #expect(!setup.merges.ask(about: row))
        setup.connection.connect(.control)
        try await eventually { setup.host.level == .control }
        setup.connection.yield(.waiting(attempt: 1, error: .closed))
        try await eventually { !setup.host.isConnected }
        #expect(!setup.merges.ask(about: row))
        #expect(setup.host.chat(of: "p").draft.isEmpty)
    }

    @Test func aQuestionAddedWhileAMessageIsOnItsWayStays() async throws {
        let setup = try Setup()
        try await setup.connect()
        let chat = setup.host.chat(of: "p")
        let row = try #require(setup.merges.list.rows.first)
        chat.draft = "On its way"
        setup.connection.set { $0.send = { try? await Task.sleep(for: .milliseconds(50)) } }
        async let sending: Void = chat.send()
        try await eventually { chat.isSending }
        #expect(setup.merges.ask(about: row))
        await sending
        #expect(setup.connection.sent == ["On its way"])
        #expect(chat.draft == "Is #221 ready for me to merge?")
        setup.connection.set { $0.send = nil }
        await chat.send()
        #expect(chat.draft.isEmpty)
    }

    /// What a person typed over the message while it went stays too.
    @Test func aDraftChangedWhileItIsSentIsNotCleared() async throws {
        let setup = try Setup()
        try await setup.connect()
        let chat = setup.host.chat(of: "p")
        chat.draft = "On its way"
        setup.connection.set { $0.send = { try? await Task.sleep(for: .milliseconds(50)) } }
        async let sending: Void = chat.send()
        try await eventually { chat.isSending }
        chat.draft = "Something else"
        await sending
        #expect(chat.draft == "Something else")
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct QuietRowTests {
    @Test func pullRequestsAddToNoBadgeAndNoCard() async throws {
        let setup = try Setup()
        try await setup.connect()
        #expect(setup.merges.list.rows.count == 1)
        #expect(setup.host.openAttentionCount == 0)
        #expect(setup.host.snapshot?.needsYouSummary == "")
        #expect(setup.host.snapshot?.overview(of: "p")?.openItems.isEmpty == true)
        #expect(setup.host.snapshot?.ticketTable(of: "s").needingYou.isEmpty == true)
    }

    @Test func theInboxOffersNothingToApproveWhileDisconnected() async throws {
        let setup = try Setup()
        let model = InboxModel(host: setup.host)
        try await setup.connect()
        #expect(model.canAnswer)
        setup.connection.yield(.waiting(attempt: 1, error: .closed))
        try await eventually { !setup.host.isConnected }
        #expect(!model.canAnswer)
        #expect(setup.merges.disconnectedNotice != nil)
        #expect(setup.merges.asOf != nil)
    }

    @Test func theDemoAnswersEverythingTheListNeeds() async throws {
        let host = LiveHost(id: .demo, paired: nil, lastSeen: nil, connect: { DemoHostConnection() })
        let merges = HumanMerges(host: host)
        try await eventually { host.snapshot != nil }
        #expect(merges.list.rows.isEmpty)
        guard case .heading("Only you can merge", note: "none saved") = merges.list.blocks.first else {
            Issue.record("\(merges.list.blocks)")
            return
        }
    }
}
