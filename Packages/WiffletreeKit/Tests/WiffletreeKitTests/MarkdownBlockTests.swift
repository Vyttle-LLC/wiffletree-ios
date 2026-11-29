import Foundation
import Testing
@testable import WiffletreeKit

struct MarkdownBlockTests {
    /// The table that is all of `source`.
    private func table(_ source: String) throws -> MarkdownTable {
        let blocks = MarkdownBlock.parse(source)
        let only = try #require(blocks.count == 1 ? blocks.first : nil)
        guard case .table(let table) = only else { throw TableExpected(blocks: blocks) }
        return table
    }

    private struct TableExpected: Error {
        let blocks: [MarkdownBlock]
    }

    @Test func aReplySplitsIntoParagraphsListsAndCode() {
        let blocks = MarkdownBlock.parse("""
            **Done**, and accepted.

            - **Change:** a table
            - **Tests:** 14 passed
            2. Then this

            ```
            swift test
            ```
            Last line
            """)
        #expect(blocks == [
            .paragraph("**Done**, and accepted."),
            .item(marker: "•", text: "**Change:** a table", depth: 0),
            .item(marker: "•", text: "**Tests:** 14 passed", depth: 0),
            .item(marker: "2.", text: "Then this", depth: 0),
            .code("swift test"),
            .paragraph("Last line"),
        ])
    }

    @Test func aTableReadsWithOrWithoutOuterPipes() throws {
        let expected = MarkdownTable(header: ["Ticket", "PR"], rows: [["Sync retry", "#12"], ["Map", "—"]])
        #expect(try table("""
            | Ticket | PR |
            |---|:--:|
            | Sync retry | #12 |
            | Map | — |
            """) == expected)
        #expect(try table("""
            Ticket | PR
            --- | ---:
            Sync retry | #12
            Map | —
            """) == expected)
    }

    @Test func aPipeInACodeSpanOrEscapedStaysInItsCell() throws {
        let table = try table("""
            | Command | Note |
            |---|---|
            | `cargo test \\| tail` | a `|` b |
            | a \\| b | c |
            """)
        #expect(table.rows == [["`cargo test | tail`", "a `|` b"], ["a | b", "c"]])
    }

    @Test func raggedRowsArePaddedOrCut() throws {
        let table = try table("""
            | A | B | C |
            |---|---|---|
            | 1 |
            | 1 | 2 | 3 | 4 |
            """)
        #expect(table.rows == [["1", "", ""], ["1", "2", "3"]])
    }

    @Test func pipedLinesWithoutADelimiterRowStayAParagraph() {
        #expect(MarkdownBlock.parse("""
            | Ticket | PR |
            | Map | #12 |
            """) == [.paragraph("| Ticket | PR |\n| Map | #12 |")])
    }

    @Test func aTableEndsAtABlankLineOrALineWithoutPipes() {
        #expect(MarkdownBlock.parse("""
            | A | B |
            |---|---|
            | 1 | 2 |
            After
            """) == [.table(MarkdownTable(header: ["A", "B"], rows: [["1", "2"]])), .paragraph("After")])
    }

    @Test func upToThreeColumnsIsAGridAndWiderIsCards() throws {
        #expect(try table("| A | B | C |\n|---|---|---|").isGrid)
        #expect(try !table("| A | B | C | D |\n|---|---|---|---|").isGrid)
    }

    @Test func aCardLeavesOutEmptyAndDashedValues() throws {
        let table = try table("""
            | Ticket | PR | State | Note |
            |---|---|---|---|
            | Map | — | **Passed** | |
            """)
        #expect(table.fields(of: table.rows[0]) == [MarkdownTable.Field(header: "State", value: "**Passed**")])
    }

    @Test func quotesNestedListsAndRules() {
        let blocks = MarkdownBlock.parse("""
            > **Note:** the host
            > restarted.
            >
            > - once
            ---
            - Top
              - Nested
                - Deeper
              - Nested again
            1. Numbered
               - Under it
            * * *
            """)
        #expect(blocks == [
            .quote([.paragraph("**Note:** the host\nrestarted."), .item(marker: "•", text: "once", depth: 0)]),
            .rule,
            .item(marker: "•", text: "Top", depth: 0),
            .item(marker: "•", text: "Nested", depth: 1),
            .item(marker: "•", text: "Deeper", depth: 2),
            .item(marker: "•", text: "Nested again", depth: 1),
            .item(marker: "1.", text: "Numbered", depth: 0),
            .item(marker: "•", text: "Under it", depth: 1),
            .rule,
        ])
    }

    @Test func fileLinksSurviveInTableCells() throws {
        let markdown = """
            | Ticket | File | PR | State |
            |---|---|---|---|
            | Map | `design/station-map.png:4` | #12 | [mockup](design/page.html) |
            """
        let files = ["design/station-map.png": "/w/design/station-map.png", "design/page.html": "/w/design/page.html"]
        let table = try table(FileLinks.linked(markdown, files: files))
        let png = FileLinks.url(for: "/w/design/station-map.png").absoluteString
        let page = FileLinks.url(for: "/w/design/page.html").absoluteString
        #expect(table.rows == [["Map", "[`design/station-map.png:4`](<\(png)>)", "#12", "[mockup](<\(page)>)"]])
    }
}
