import Foundation
import SwiftUI
import Synchronization
import Testing
import UIKit
import Vision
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

    /// Pull requests that pass, in a repository checked just now.
    static func snapshot(tickets count: Int = 1) throws -> Snapshot {
        let json: [String: Any] = [
            "projects": [["id": "p", "name": "Tide alerts"]],
            "sessions": [[
                "id": "s", "projectId": "p", "name": "Tide alerts", "role": "project_orchestrator", "provider": "claude", "status": "ready",
            ]],
            "attention": [],
            "repositories": [["id": "r", "name": "tidepool", "base": "origin/main"]],
            "tickets": (0..<count).map { ticket("t\($0)", 221 + $0, state: "passed") },
            "pullRequestChecks": [["repositoryId": "r", "checkedAt": Int(Date().timeIntervalSince1970 * 1000) - 1000, "watched": true]],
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

    /// Home's row goes by the checks too, which would soon look old.
    @Test func openingHomeFetchesAtOnceAndEachMinute() async throws {
        let setup = try Setup()
        setup.merges.isActive = true
        try await setup.connect()
        let before = setup.connection.snapshots
        setup.merges.isHomeOpen = true
        try await eventually { setup.connection.snapshots == before + 1 }
        try await eventually { setup.clock.sleepers == 1 }
        setup.clock.pass()
        try await eventually { setup.connection.snapshots == before + 2 }
        #expect(Set(setup.clock.asked) == [.seconds(60)])
    }

    @Test(arguments: ["background", "another screen", "stopped"])
    func fetchingStopsWhenHomeIsHidden(how: String) async throws {
        let setup = try Setup()
        try await setup.connect()
        setup.merges.isActive = true
        setup.merges.isHomeOpen = true
        try await eventually { setup.clock.sleepers == 1 }
        switch how {
        case "background": setup.merges.isActive = false
        case "another screen": setup.merges.isHomeOpen = false
        default: setup.merges.stop()
        }
        try await settle()
        #expect(setup.clock.sleepers == 0)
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
        #expect(merges.list.rows.isEmpty && merges.list.home == "Pull requests not known until Demo Mac answers.")
        second.connect()
        try await eventually { merges.list.rows.map(\.number) == [221] }
    }
}

/// Pairing the shown Mac again stops its host and puts a new one with the same id in its place,
/// so the shell showing it stays. The real views are shown in a window, as only they can keep the
/// old host.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct PairingAgainTests {
    /// The app showing its one Mac, each connection answering with its number of pull requests.
    @MainActor
    private final class Shown {
        let first = MergesConnection(snapshot: try! Setup.snapshot())
        let second = MergesConnection(snapshot: try! Setup.snapshot(tickets: 3))
        let app: AppModel
        let window: UIWindow

        init() throws {
            let mac = PairedHost.fake("Studio Mac")
            let store = InMemoryPairedHostStore([mac])
            var connections = [first, second]
            app = AppModel(.init(
                store: store, preferences: Preferences(UserDefaults(suiteName: "tests.\(UUID())")!),
                connect: { _ in connections.removeFirst() }, demo: { DemoHostConnection() }, pair: { _ in mac }, deviceName: "Test iPhone"
            ))
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            window = UIWindow(windowScene: scene)
        }

        func pairAgain(_ level: AccessLevel) async throws {
            let code = #"{"host_key":"\#(DeviceKey().publicKey.base64EncodedString())","host_name":"Studio Mac","addresses":["192.168.1.20"],"port":47821,"secret":"\#(Data(count: 16).base64EncodedString())"}"#
            _ = try await app.pair(try QRPayload(scanned: code))
            second.connect(level)
            try await eventually { app.selected?.snapshot?.tickets.count == 3 }
            try await Task.sleep(for: .milliseconds(300))
        }

        func show(_ view: some View) async throws {
            window.rootViewController = UIHostingController(rootView: view.environment(app))
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(600))
        }

        /// What the window's pixels read.
        func text() throws -> String {
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let request = VNRecognizeTextRequest()
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: try #require(image.cgImage)).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }
    }

    /// The shell's own modifier around one tab, kept through the change of host as the shell is.
    private struct Tab<Content: View>: View {
        @Environment(AppModel.self) private var app
        @ViewBuilder let content: Content

        var body: some View {
            if let host = app.selected {
                content
                    .modifier(WithHumanMerges(host: host, isInboxOpen: true))
                    .environment(host)
                    .id(host.id)
            }
        }
    }

    private struct Probe: View {
        @Environment(HumanMerges.self) private var merges
        let saw: (HumanMerges) -> Void

        var body: some View {
            Color.clear.onAppear { saw(merges) }
        }
    }

    @Test func homesRowFollowsTheNewHost() async throws {
        let shown = try Shown()
        defer { shown.window.isHidden = true }
        try await shown.show(RootView(terminals: Terminals(deviceID: { nil })))
        shown.first.connect()
        try await eventually { shown.app.selected?.snapshot != nil }
        try await Task.sleep(for: .milliseconds(300))
        #expect(try shown.text().contains("1 only you can merge"))
        try await shown.pairAgain(.control)
        #expect(try shown.text().contains("3 only you can merge"))
    }

    /// From View only to Control, which only the new host knows.
    @Test func theInboxFollowsTheNewHost() async throws {
        let shown = try Shown()
        defer { shown.window.isHidden = true }
        try await shown.show(Tab { InboxTab(terminals: Terminals(deviceID: { nil })) })
        shown.first.connect(.viewOnly)
        try await eventually { shown.app.selected?.snapshot != nil }
        try await Task.sleep(for: .milliseconds(300))
        let before = try shown.text()
        #expect(before.contains("#221 into main") && !before.contains("#222 into main"))
        #expect(before.contains("This iPhone can read") && !before.contains("Ask coordinator"))
        try await shown.pairAgain(.control)
        let after = try shown.text()
        #expect(after.contains("#222 into main"))
        #expect(after.contains("Ask coordinator") && !after.contains("This iPhone can read"))
    }

    @Test func theNewConnectionIsFetchedFromWhileTheListShows() async throws {
        let shown = try Shown()
        defer { shown.window.isHidden = true }
        var merges: HumanMerges?
        try await shown.show(Tab { Probe { merges = $0 } })
        shown.first.connect()
        try await eventually { shown.app.selected?.snapshot != nil }
        try await shown.pairAgain(.control)
        let kept = try #require(merges)
        #expect(kept.host === shown.app.selected)
        let (first, second) = (shown.first.snapshots, shown.second.snapshots)
        // A test's own window has no scene phase to say that the app came to the front.
        kept.isActive = false
        kept.isActive = true
        try await eventually { shown.second.snapshots > second }
        #expect(shown.first.snapshots == first)
    }

    @Test func eachMinuteFetchesFromTheNewConnection() async throws {
        let old = try Setup()
        let new = try Setup()
        try await old.connect()
        try await new.connect()
        old.showList()
        try await eventually { old.clock.sleepers == 1 }
        old.merges.host = new.host
        let before = (old: old.connection.snapshots, new: new.connection.snapshots)
        old.clock.pass()
        try await eventually { new.connection.snapshots == before.new + 1 }
        #expect(old.connection.snapshots == before.old)
    }

    @Test func askReachesTheNewHostsChat() async throws {
        let old = try Setup()
        let new = try Setup()
        try await old.connect()
        try await new.connect()
        old.merges.host = new.host
        let row = try #require(old.merges.list.rows.first)
        #expect(old.merges.ask(about: row))
        #expect(new.host.chat(of: "p").draft == row.question)
        #expect(old.host.chat(of: "p").draft.isEmpty)
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct AskCoordinatorTests {
    @Test func askingPutsAnUnsentQuestionInTheProjectsChat() async throws {
        let setup = try Setup()
        try await setup.connect()
        let row = try #require(setup.merges.list.rows.first)
        #expect(setup.merges.ask(about: row))
        #expect(setup.host.chat(of: "p").draft == "Is tidepool #221 ready for me to merge?")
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
        #expect(chat.draft == "\(typed)\n\nIs tidepool #221 ready for me to merge?")
        #expect(setup.merges.ask(about: row))
        #expect(chat.draft == "\(typed)\n\nIs tidepool #221 ready for me to merge?")
    }

    @Test func eachPullRequestCanBeAskedAboutAndToldApart() async throws {
        let setup = try Setup()
        try await setup.connect()
        let chat = setup.host.chat(of: "p")
        // Two repositories' pull requests with one number, and one whose repository isn't known.
        let questions = ["tidepool #12", "shoreline #12", "#12"].map { "Is \($0) ready for me to merge?" }
        questions.forEach(chat.addToDraft)
        #expect(chat.draft == questions.joined(separator: "\n\n"))
        // Only the very question the last block holds is not added again.
        chat.addToDraft(questions[2])
        #expect(chat.draft == questions.joined(separator: "\n\n"))
        chat.addToDraft(questions[0])
        #expect(chat.draft == (questions + [questions[0]]).joined(separator: "\n\n"))
        // Words typed after it are still in its block.
        chat.draft += " Today, please."
        let typed = chat.draft
        chat.addToDraft(questions[0])
        #expect(chat.draft == typed)
        chat.draft += "\n\nAnother thought"
        chat.addToDraft(questions[0])
        #expect(chat.draft == "\(typed)\n\nAnother thought\n\n\(questions[0])")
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
        #expect(chat.draft == "Is tidepool #221 ready for me to merge?")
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

/// What a window's pixels read.
@MainActor
private func text(in window: UIWindow) throws -> String {
    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
    }
    let request = VNRecognizeTextRequest()
    request.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: try #require(image.cgImage)).perform([request])
    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
}

/// A check ages while nothing the screen observes changes. It waits for the row's own half minute.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct HomeRowFollowsTimeTests {
    @MainActor
    private final class Later {
        var minutes = 0.0
    }

    @Test func homeStopsCountingAPullRequestOnceItsCheckIsOld() async throws {
        let setup = try Setup()
        try await setup.connect()
        let later = Later()
        let merges = HumanMerges(host: setup.host, now: { Date().addingTimeInterval(later.minutes * 60) })
        let app = AppModel(.init(
            store: InMemoryPairedHostStore([]), preferences: Preferences(UserDefaults(suiteName: "tests.\(UUID())")!),
            connect: { _ in FakeConnection() }, demo: { DemoHostConnection() }, pair: { _ in .fake("Studio Mac") },
            deviceName: "Test iPhone"
        ))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: ProjectsTab(terminals: Terminals(deviceID: { nil }), path: .constant([]))
                .environment(app).environment(setup.host).environment(merges))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(600))
        #expect(try text(in: window).contains("1 only you can merge"))

        let snapshots = setup.connection.snapshots
        later.minutes = 11
        var shown = try text(in: window)
        for _ in 0..<40 where shown.contains("only you can merge") {
            try await Task.sleep(for: .seconds(1))
            shown = try text(in: window)
        }
        #expect(!shown.contains("only you can merge"))
        #expect(shown.contains("not checked since"))
        // Nothing arrived from the host to cause it.
        #expect(setup.connection.snapshots == snapshots)
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct QuietRowTests {
    /// Before a first snapshot, the Inbox's banner says "Not connected" once the connection has
    /// stopped, so the list says nothing of its own then.
    @Test(arguments: [true, false])
    func theBannersNotConnectedIsNotSaidAgain(hasStopped: Bool) async throws {
        let setup = try Setup()
        setup.connection.yield(hasStopped ? .failed(.closed) : .waiting(attempt: 1, error: .closed))
        try await eventually { setup.host.lastFailure != nil }
        #expect(setup.host.snapshot == nil)
        #expect(setup.host.connectionNotice?.text.hasPrefix("Not connected") == hasStopped)
        #expect(setup.merges.list.note == (hasStopped ? nil : "Pull requests not known until Demo Mac answers."))
    }

    @Test func pullRequestsAddToNoBadgeAndNoCard() async throws {
        let setup = try Setup()
        try await setup.connect()
        #expect(setup.merges.list.rows.count == 1)
        #expect(setup.host.openAttentionCount == 0)
        #expect(setup.host.inboxCount == 0)
        #expect(setup.host.snapshot?.needsYouSummary(ready: setup.host.ready) == "")
        #expect(setup.host.snapshot?.overview(of: "p", ready: setup.host.ready)?.openItems.isEmpty == true)
        #expect(setup.host.snapshot?.ticketTable(of: "s", ready: setup.host.ready).needingYou.isEmpty == true)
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
        // The notice says it, so the list adds no line of its own; Home has no notice.
        #expect(setup.merges.list.rows.isEmpty && setup.merges.list.note == nil)
        #expect(setup.merges.list.home == "Pull requests not checked: not connected.")
    }

    @Test func theDemoAnswersEverythingTheListNeeds() async throws {
        let host = LiveHost(id: .demo, paired: nil, lastSeen: nil, connect: { DemoHostConnection() })
        let merges = HumanMerges(host: host)
        try await eventually { host.snapshot != nil && host.isConnected }
        #expect(merges.list.rows.isEmpty)
        #expect(merges.list.note == "No pull request to show.")
        #expect(merges.list.home == nil)
    }
}
