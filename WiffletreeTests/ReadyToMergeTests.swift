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
        #expect(host.ready.count == 2 && host.needYouCount == 3 && host.inboxCount == 3 && host.openAttentionCount == 1)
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
        #expect(passing.asked == [.seconds(6 * 60 + 0.1)])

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
        #expect(table.needingYou == ["t88"] && table.doneNeedingYou == 1 && table.archivedCount == 3)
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
        #expect(item.kindTitle == "Hand check" && item.isQuestion && item.canDismiss)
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
        #expect(item.handCheck == nil && item.title == "Which tiles?" && item.detail == "Context")
        #expect(item.kindTitle == "Coordinator" && item.handCheckPlace == nil && item.handCheckURL == nil && item.marked == nil)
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
        #expect(elements.filter { $0.label == "The coordinator’s words" }.map(\.value) == [text])
        #expect(elements.contains { $0.label == "Try #90 by hand:" })
        #expect(elements.contains { $0.label == HandCheck.consequence })
        #expect(elements.contains { $0.label == HandCheck.dismissal })
        #expect(!elements.contains { $0.label.contains("ESCAPED") || $0.value.contains("ESCAPED") })
        let buttons: [String] = elements.filter(\.isButton).map(\.label)
        #expect(buttons.filter { $0 != "Open on GitHub" } == ["It works", "A problem"])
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
            let linear = [r, g, b].map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        for (text, ground) in [(Tidal.green, Tidal.surface), (Tidal.yellow, Tidal.surface), (Tidal.onAccent, Tidal.accent)] {
            let pair = [luminance(text), luminance(ground)].sorted()
            #expect((pair[1] + 0.05) / (pair[0] + 0.05) >= 4.5)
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

    /// What VoiceOver finds in the view, in order.
    private func spoken(_ view: some View) async throws -> [(label: String, value: String, isButton: Bool)] {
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
