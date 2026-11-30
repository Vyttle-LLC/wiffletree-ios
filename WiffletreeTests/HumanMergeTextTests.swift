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
    /// The narrowest iPhone that runs iOS 26, and the 16 Pro.
    nonisolated static let widths: [CGFloat] = [375, 402]
    nonisolated static let sizes: [DynamicTypeSize] = [.large, .xxLarge, .accessibility5]

    /// Long enough that a row sharing out its height would cut it, as a question's was.
    private let longTitle = """
        Show every station's threshold, its last alert and the station's own clock on the station page, under the map, \
        and keep them there when the station is offline, with the time each was last read, so that nobody takes an old \
        reading for a new one. The harbour office reads this page on a small screen, so nothing on it may be cut, and \
        a station without a threshold says so rather than showing an empty line where its threshold would be.
        """

    /// The line that names a repository, two cards with both buttons, and the link.
    @Test(arguments: widths, sizes)
    func theLineEveryRowAndTheLinkShowWhole(width: CGFloat, size: DynamicTypeSize) async throws {
        let list = try list(of: snapshot(checkedMinutesAgo: 17))
        #expect(list.note == "Pull requests in another-repository-with-a-long-name not checked since 9:24.")
        let layouts = try await layouts(of: list, width: width, size: size)
        // The line, the heading, two rows of three texts and two buttons, and the link.
        #expect(layouts.count == 13)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    @Test(arguments: widths, sizes)
    func noRowsShowTheirLineAndTheLinkWhole(width: CGFloat, size: DynamicTypeSize) async throws {
        let none = list(of: try decode([:]))
        #expect(none.note == "No pull request to show.")
        let empty = try await layouts(of: none, width: width, size: size)
        #expect(empty.count == 2)
        #expect(empty.filter(\.isTruncated).isEmpty)
        // The "Not connected" notice says it, so only the link is the list's.
        let disconnected = try await layouts(
            of: list(of: try snapshot(checkedMinutesAgo: 1), isConnected: false), width: width, size: size)
        #expect(disconnected.count == 1)
        #expect(disconnected.filter(\.isTruncated).isEmpty)
    }

    /// A list doesn't always offer a row too little height, which is what cut the question cards,
    /// so this offers it.
    @Test(arguments: widths, sizes)
    func aRowOfferedTooLittleHeightShowsWhole(width: CGFloat, size: DynamicTypeSize) async throws {
        let list = try list(of: snapshot(checkedMinutesAgo: 17))
        let layouts = try await textLayouts(width: width, size: size) {
            VStack(spacing: 0) { HumanMergeRows(list: list, ask: { _ in }, showLeftOut: {}) }
                .frame(width: width, height: 100, alignment: .top)
        }
        #expect(layouts.count == 13)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    @Test(arguments: widths, sizes)
    func buttonTitlesBreakOnlyBetweenWords(width: CGFloat, size: DynamicTypeSize) async throws {
        let list = try list(of: snapshot(checkedMinutesAgo: 1))
        // A stack keeps the rows' order: above the first card comes the heading, and a card's
        // buttons follow its three texts.
        let layouts = try await textLayouts(width: width, size: size) {
            VStack { HumanMergeRows(list: list, ask: { _ in }, showLeftOut: {}) }.padding(.horizontal, 16)
        }
        try #require(layouts.count == 17)
        // At the larger sizes "Ask coordinator" wraps between its words.
        #expect(layouts[4].count <= (size == .large ? 1 : 2))
        #expect(layouts[5].count == 1)
    }

    @Test(arguments: widths, sizes)
    func theSheetShowsWhole(width: CGFloat, size: DynamicTypeSize) async throws {
        let list = try list(of: snapshot(checkedMinutesAgo: 17, error: longTitle))
        #expect(list.leftOut.map(\.title) == ["Not checked now", "What it shows", "Left out, though some may be open"])
        let layouts = try await textLayouts(width: width, size: size) { LeftOutSheet(sections: list.leftOut) }
        // "Done", the sheet's title, then each section's title and lines.
        #expect(layouts.count == 2 + list.leftOut.reduce(0) { $0 + 1 + $1.lines.count })
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    @Test(arguments: widths, sizes)
    func homesQuietRowShowsWhole(width: CGFloat, size: DynamicTypeSize) async throws {
        let count = try #require(list(of: snapshot(checkedMinutesAgo: 1)).home)
        #expect(count == "3 only you can merge")
        let line = try #require(list(of: snapshot(checkedMinutesAgo: 17, passing: false)).home)
        #expect(line == "Pull requests in another-repository-with-a-long-name not checked since 9:24.")
        for text in [count, line] {
            let layouts = try await textLayouts(width: width, size: size) {
                RowGroup { Button {} label: { HumanMergesRow(text: text) } }
            }
            #expect(layouts.count == 1)
            #expect(layouts.filter(\.isTruncated).isEmpty)
        }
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

    private func layouts(of list: HumanMergeList, width: CGFloat, size: DynamicTypeSize) async throws -> [Text.Layout] {
        try await textLayouts(width: width, size: size) {
            List { HumanMergeRows(list: list, ask: { _ in }, showLeftOut: {}) }.listStyle(.plain)
        }
    }

    private func list(of snapshot: Snapshot, isConnected: Bool = true) -> HumanMergeList {
        HumanMergeList(.init(
            snapshot: snapshot, asOf: now, hostName: "Studio Mac", isConnected: isConnected, hasControl: true, now: now, time: { _ in "9:24" }
        ))
    }

    /// Two pull requests in a repository just checked and, unless `passing` is false, a third in
    /// one checked `minutes` ago.
    private func snapshot(checkedMinutesAgo minutes: Int, error: String? = nil, passing: Bool = true) throws -> Snapshot {
        let milliseconds = Int(now.timeIntervalSince1970 * 1000)
        let checkedAt = milliseconds - minutes * 60_000
        var other = ticket("t3", 88, state: "passed", checks: "success")
        other["repositoryId"] = "other"
        let checks = passing ? "success" : "failure"
        return try decode([
            "repositories": [
                ["id": "r", "name": "a-repository-with-a-long-name", "base": "origin/main"],
                ["id": "other", "name": "another-repository-with-a-long-name", "base": "origin/main"],
            ],
            "tickets": [ticket("t1", 221, state: "passed", checks: checks), ticket("t2", 222, state: "passed", checks: checks), other],
            "ticketsOwned": ["s": 5],
            "pullRequestChecks": [
                ["repositoryId": "r", "checkedAt": milliseconds, "watched": true],
                [
                    "repositoryId": "other", "checkedAt": checkedAt, "error": error.map { $0 as Any } ?? NSNull(), "watched": true,
                    "nextAt": checkedAt + 3_600_000,
                ],
            ],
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
    private func textLayouts(
        width: CGFloat = 375, size: DynamicTypeSize, of view: () throws -> some View
    ) async throws -> [Text.Layout] {
        var layouts: [Text.Layout] = []
        let reporting = try view().overlayPreferenceValue(Text.LayoutKey.self) { anchored in
            Color.clear.onChange(of: anchored.map(\.layout), initial: true) { _, latest in layouts = latest }
        }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        // Tall enough that everything is on screen at the largest size.
        window.frame = CGRect(x: 0, y: 0, width: width, height: 14_000)
        window.rootViewController = UIHostingController(rootView: reporting.environment(\.dynamicTypeSize, size))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1))
        return layouts
    }
}
