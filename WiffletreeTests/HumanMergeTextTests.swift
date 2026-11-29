import SwiftUI
import Testing
import UIKit
import WiffletreeDesignSystem
import WiffletreeKit
@testable import Wiffletree

/// What a person decides on must show whole, as `InboxTextTests` checks the cards: the real views
/// are laid out in a list in a window, since it is a list row that offers its content a height to
/// share out.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(2)))
struct HumanMergeTextTests {
    /// The narrowest iPhone that runs iOS 26.
    nonisolated static let width: CGFloat = 375
    nonisolated static let sizes: [DynamicTypeSize] = [.large, .xxLarge, .accessibility5]

    /// Long enough that a row sharing out its height would cut it, as a question's was.
    private let longTitle = """
        Show every station's threshold, its last alert and the station's own clock on the station page, under the map, \
        and keep them there when the station is offline, with the time each was last read, so that nobody takes an old \
        reading for a new one. The harbour office reads this page on a small screen, so nothing on it may be cut, and \
        a station without a threshold says so rather than showing an empty line where its threshold would be.
        """

    @Test(arguments: sizes)
    func everyRowAndItsButtonsShowWhole(size: DynamicTypeSize) async throws {
        let layouts = try await layouts(of: try snapshot(checkedMinutesAgo: 1), size: size)
        // Two headings, the note, when rows were read, the not read, the not checked and the foot,
        // then two rows of three texts and two buttons, and a number-only row without GitHub's.
        #expect(layouts.count == 21)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    @Test(arguments: sizes)
    func staleBoxesAndDisconnectedRowsShowWhole(size: DynamicTypeSize) async throws {
        let stale = try await layouts(
            of: try snapshot(checkedMinutesAgo: 17, error: "gh: To get started with GitHub CLI, please run gh auth login on the Mac"), size: size
        )
        // The box's two texts in place of the note and the line under it, and no Ask.
        #expect(stale.count == 19)
        #expect(stale.filter(\.isTruncated).isEmpty)
        let disconnected = try await layouts(of: try snapshot(checkedMinutesAgo: 1), isConnected: false, size: size)
        #expect(disconnected.count == 16)
        #expect(disconnected.filter(\.isTruncated).isEmpty)
    }

    /// A list doesn't always offer a row too little height, which is what cut the question cards,
    /// so this offers it.
    @Test(arguments: sizes)
    func aRowOfferedTooLittleHeightShowsWhole(size: DynamicTypeSize) async throws {
        let list = try list(of: snapshot(checkedMinutesAgo: 17, error: longTitle))
        let layouts = try await textLayouts(size: size) {
            VStack(spacing: 0) { HumanMergeRows(list: list) { _ in } }
                .frame(width: Self.width, height: 100, alignment: .top)
        }
        #expect(layouts.count == 19)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    @Test(arguments: sizes)
    func buttonTitlesBreakOnlyBetweenWords(size: DynamicTypeSize) async throws {
        // Above the first card come the heading, the note and the line; a card's buttons follow
        // its three texts.
        let fresh = try await rowLayouts(of: try snapshot(checkedMinutesAgo: 1), size: size)
        try #require(fresh.count == 21)
        // At the larger sizes "Ask coordinator" and "See on GitHub" wrap between words.
        let mostLines = size == .large ? 1 : 2
        #expect(fresh[6].count <= mostLines)
        #expect(fresh[7].count == 1)

        // The box's two texts and the heading, then the same; an old row has one button.
        let stale = try await rowLayouts(of: try snapshot(checkedMinutesAgo: 17), size: size)
        try #require(stale.count == 19)
        #expect(stale[6].count <= mostLines)
    }

    /// As `layouts`, but in a stack, which keeps the rows' order.
    private func rowLayouts(of snapshot: Snapshot, size: DynamicTypeSize) async throws -> [Text.Layout] {
        let list = list(of: snapshot)
        return try await textLayouts(size: size) {
            VStack { HumanMergeRows(list: list) { _ in } }.padding(.horizontal, 16)
        }
    }

    @Test(arguments: sizes)
    func homesQuietRowShowsWhole(size: DynamicTypeSize) async throws {
        let row = try #require(list(of: snapshot(checkedMinutesAgo: 1)).home)
        #expect(row.title == "At least 3 only you can merge")
        let layouts = try await textLayouts(size: size) {
            RowGroup { Button {} label: { HumanMergesRow(row: row) } }
        }
        #expect(layouts.count == 2)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    nonisolated static let counts: [(Int, Int, Int)] = [(3, 0, 27), (2, 1, 4), (12, 11, 127)]

    @Test(arguments: sizes, counts)
    func theSheetsHeaderIsNeverCut(size: DynamicTypeSize, counts: (Int, Int, Int)) async throws {
        let table = try table(working: counts.0, inReview: counts.1, done: counts.2)
        let layouts = try await textLayouts(size: size) {
            TidalList { Section {} header: { TicketsHeader(table: table) } }
        }
        #expect(layouts.filter(\.isTruncated).isEmpty)
        // One line of its own, or the title over the counts.
        if size == .accessibility5 { #expect(layouts.count == 2) }
        if size == .large && counts.1 == 0 { #expect(layouts.count == 1) }
    }

    @Test(arguments: sizes, counts)
    func thePinnedLineIsNeverCut(size: DynamicTypeSize, counts: (Int, Int, Int)) async throws {
        let table = try table(working: counts.0, inReview: counts.1, done: counts.2, needingYou: true)
        let layouts = try await textLayouts(size: size) {
            VStack { PinnedTicketsLine(table: table) {} }.padding(.horizontal, 12)
        }
        #expect(layouts.count == 2)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    @Test(arguments: sizes)
    func aTicketRowIsNeverCut(size: DynamicTypeSize) async throws {
        let table = try table(working: 1, inReview: 1, done: 0, title: longTitle)
        let layouts = try await textLayouts(size: size) {
            NavigationStack { TidalList { ForEach(table.inProgress) { TicketRow(ticket: $0, needsYou: true) } } }
        }
        #expect(layouts.count == 2 * 4)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    // MARK: - What is laid out

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func layouts(of snapshot: Snapshot, isConnected: Bool = true, size: DynamicTypeSize) async throws -> [Text.Layout] {
        let list = list(of: snapshot, isConnected: isConnected)
        return try await textLayouts(size: size) {
            List { HumanMergeRows(list: list) { _ in } }.listStyle(.plain)
        }
    }

    private func list(of snapshot: Snapshot, isConnected: Bool = true) -> HumanMergeList {
        HumanMergeList(.init(
            snapshot: snapshot, asOf: now, hostName: "Studio Mac", isConnected: isConnected, hasControl: true, now: now, time: { _ in "9:24" }
        ))
    }

    private func snapshot(checkedMinutesAgo minutes: Int, error: String? = nil) throws -> Snapshot {
        let checkedAt = Int(now.timeIntervalSince1970 * 1000) - minutes * 60_000
        return try decode([
            "repositories": [["id": "r", "name": "a-repository-with-a-long-name", "base": "origin/main"]],
            "tickets": [
                ticket("t1", 221, state: "passed", checks: "success"), ticket("t2", 222, state: "passed", checks: "failure"),
                ["id": "t3", "coordinatorId": "s", "repositoryId": "r", "title": "", "brief": "", "branch": "b", "state": "closed"],
            ],
            // Two more are finished, one with its number on the host's list.
            "ticketsOwned": ["s": 5],
            "meFacts": ["p": ["merges": [["ticketId": "t4", "number": 34, "base": "main"]]]],
            "pullRequestChecks": [[
                "repositoryId": "r", "checkedAt": checkedAt, "error": error.map { $0 as Any } ?? NSNull(), "watched": true,
                "nextAt": checkedAt + 3_600_000,
            ]],
        ])
    }

    private func table(working: Int, inReview: Int, done: Int, needingYou: Bool = false, title: String = "Retry") throws -> TicketTable {
        let open = (0..<working).map { ticket("w\($0)", 300 + $0, state: "assigned", checks: "success", title: title) }
            + (0..<inReview).map { ticket("r\($0)", 400 + $0, state: "passed", checks: "success", title: title) }
        let snapshot = try decode(["tickets": open.enumerated().map { index, ticket in
            index == 0 && needingYou ? ticket.merging(["publishing": ["waiting": "a"]]) { $1 } : ticket
        }])
        return TicketTable(tickets: snapshot.tickets, owned: open.count + done, openItems: ["a"])
    }

    private func ticket(_ id: String, _ number: Int, state: String, checks: String, title: String? = nil) -> [String: Any] {
        [
            "id": id, "coordinatorId": "s", "repositoryId": "r", "title": title ?? longTitle, "brief": "", "branch": "b", "state": state,
            "verification": ["cycle": 1, "maxRounds": 3, "outcome": "passed", "rounds": []],
            "pullRequest": [
                "number": number, "url": "https://github.com/o/tidepool/pull/\(number)", "state": "open", "draft": false, "base": "main",
                "mergeState": "clean", "checks": checks,
            ],
        ]
    }

    private func decode(_ json: [String: Any]) throws -> Snapshot {
        let workspace: [String: Any] = [
            "projects": [["id": "p", "name": "Tide alerts for every harbour"]],
            "sessions": [[
                "id": "s", "projectId": "p", "name": "Tide alerts", "role": "project_orchestrator", "provider": "claude", "status": "ready",
            ]],
            "attention": [],
        ]
        return try JSONDecoder().decode(Snapshot.self, from: JSONSerialization.data(withJSONObject: workspace.merging(json) { $1 }))
    }

    /// The layout of every `Text` in the view, once the view has settled: a list settles on a
    /// row's height over several passes.
    private func textLayouts(size: DynamicTypeSize, of view: () throws -> some View) async throws -> [Text.Layout] {
        var layouts: [Text.Layout] = []
        let reporting = try view().overlayPreferenceValue(Text.LayoutKey.self) { anchored in
            Color.clear.onChange(of: anchored.map(\.layout), initial: true) { _, latest in layouts = latest }
        }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        // Tall enough that everything is on screen at the largest size.
        window.frame = CGRect(x: 0, y: 0, width: Self.width, height: 14_000)
        window.rootViewController = UIHostingController(rootView: reporting.environment(\.dynamicTypeSize, size))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1))
        return layouts
    }
}
