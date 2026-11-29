import Foundation
import Testing

@testable import GhosttyTerminal

extension Tests.ScreenTests {
    @Test func linksThePinnedVersion() {
        #expect(Terminal.engineVersion == "1.0.2")
    }

    @Test func aRecordedStreamDrawsTheExpectedCells() async throws {
        let terminal = try await make(
            "a\u{1b}[1;3;4:3;58;2;1;2;3;38;2;255;128;0;48;5;1mB\u{1b}[0m界e\u{301}👩\u{200d}💻\r\n\u{1b}[2;5;7;8;9;53mx")
        let theme = Terminal.Theme(
            foreground: RGB(1, 1, 1), background: RGB(2, 2, 2), cursor: RGB(3, 3, 3),
            ansi: Array(repeating: RGB(9, 8, 7), count: 16))
        try await terminal.setTheme(theme)
        let screen = try await terminal.snapshot()
        #expect(screen.foreground == theme.foreground)
        #expect(screen.background == theme.background)
        #expect(screen.cursorColor == theme.cursor)
        let cells = screen.rows[0].cells
        #expect(cells.count == 20)
        #expect(cells[..<5].map(\.text) == ["a", "B", "界", "", "e\u{301}"])
        #expect(cells[2].width == .wide && cells[3].width == .spacer)
        #expect(cells[0].foreground == nil && cells[0].background == nil)
        #expect(cells[1].foreground == RGB(255, 128, 0))
        #expect(cells[1].background == RGB(9, 8, 7))
        #expect(cells[1].underlineColor == RGB(1, 2, 3))
        var expected = Snapshot.Attributes()
        (expected.bold, expected.italic, expected.underline) = (true, true, .curly)
        #expect(cells[1].attributes == expected)
        var other = Snapshot.Attributes()
        (other.faint, other.blink, other.inverse) = (true, true, true)
        (other.invisible, other.strikethrough, other.overline) = (true, true, true)
        #expect(screen.rows[1].cells[0].attributes == other)
    }

    @Test func theCursorHasAPlaceAndShapeAndCanHide() async throws {
        let terminal = try await make("ab\r\nc\u{1b}[6 q")
        let cursor = try #require(try await terminal.snapshot().cursor)
        #expect(
            cursor
                == Snapshot.Cursor(column: 1, row: 1, shape: .bar, blinking: false, onWideTail: false))
        try await terminal.run("\u{1b}[?25l")
        #expect(try await terminal.snapshot().cursor == nil)
    }

    @Test func aSnapshotReadsAgainOnlyTheRowsThatChanged() async throws {
        let terminal = try await make("one\r\ntwo\r\n")
        #expect(try await terminal.snapshot().damage == .everything)
        let same = try await terminal.snapshot()
        #expect(same.damage == .nothing && same.rows.allSatisfy { !$0.changed })
        try await terminal.run("three")
        let screen = try await terminal.snapshot()
        #expect(screen.damage == .rows)
        #expect(screen.rows.map(\.changed) == [false, false, true, false, false])
        #expect(screen.rows.map(\.text) == ["one", "two", "three", "", ""])
    }

    @Test(arguments: [
        "\u{1b}]10;#00ff00\u{7}", "\u{1b}]11;#ff0000\u{7}", "\u{1b}[?5h", "\u{1b}]4;1;#0000ff\u{7}",
    ])
    func aChangeOfTheScreensColorsChangesEveryRow(sequence: String) async throws {
        let terminal = try await make()
        let theme = Terminal.Theme(
            foreground: RGB(1, 1, 1), background: RGB(2, 2, 2), cursor: RGB(3, 3, 3), ansi: [])
        try await terminal.setTheme(theme)
        try await terminal.run("red \u{1b}[31mx")
        let before = try await terminal.snapshot()
        // Set, and set back.
        for step in [sequence, "\u{1b}]110\u{7}\u{1b}]111\u{7}\u{1b}]104\u{7}\u{1b}[?5l"] {
            try await terminal.run(step)
            let after = try await terminal.snapshot()
            #expect(after.damage == .everything && after.rows.allSatisfy(\.changed))
            #expect(after.rows.map(\.text) == before.rows.map(\.text))
            #expect(try await terminal.snapshot().damage == .nothing)
        }
        let after = try await terminal.snapshot()
        #expect((after.foreground, after.background) == (theme.foreground, theme.background))
        // Set to what they are already.
        try await terminal.run("\u{1b}]11;#020202\u{7}")
        #expect(try await terminal.snapshot().damage == .nothing)
    }

    @Test func aSelectionChangesTheRowsItCovers() async throws {
        let terminal = try await make("one\r\ntwo")
        _ = try await terminal.snapshot()
        for expected in [0..<20, nil] as [Range<Int>?] {
            if expected == nil {
                try await terminal.clearSelection()
            } else {
                try await terminal.selectAll()
            }
            let screen = try await terminal.snapshot()
            #expect(screen.rows[0].changed && screen.rows[0].selected == expected)
        }
    }

    @Test func aCellsTextIsDrawnUpToALimit() async throws {
        let terminal = try await make("a" + String(repeating: "\u{301}", count: 5000) + "b")
        let cells = try await terminal.snapshot().rows[0].cells
        #expect(cells[0].text.unicodeScalars.count == 16 && cells[1].text == "b")
    }

    @Test func longLinesWrapAndAWideCharacterMovesDownWhole() async throws {
        let terminal = try await make(String(repeating: "x", count: 19) + "界y")
        let rows = try await terminal.snapshot().rows
        #expect(rows[0].wraps && !rows[1].wraps)
        #expect(rows[0].cells[19].width == .spacer)
        #expect(rows[1].cells[0].text == "界" && rows[1].text == "界y")
    }

    @Test func resizingReflowsAndStaysWithinTheGridLimits() async throws {
        let terminal = try await make("0123456789")
        var narrow = size
        narrow.columns = 5
        #expect(try await terminal.resize(narrow).size == narrow)
        #expect(try await terminal.lines()[..<2] == ["01234", "56789"])
        for asked in [0, 1, -1, Int.min, Int.max] {
            let used = try await terminal.resize(
                Terminal.Size(columns: asked, rows: asked, cellWidth: 0, cellHeight: 0)
            ).size
            #expect(Limits.columns.contains(used.columns) && Limits.rows.contains(used.rows))
            #expect(try await terminal.snapshot().rows.count == used.rows)
        }
    }

    @Test func aResizeToOneColumnAndBackKeepsTheText() async throws {
        let terminal = try await make("hello 界 e\u{301}")
        var narrow = size
        narrow.columns = 1
        #expect(try await terminal.resize(narrow).size.columns == 2)
        _ = try await terminal.snapshot()
        _ = try await terminal.resize(size)
        #expect(try await terminal.lines()[0] == "hello 界 e\u{301}")
    }

    @Test func theViewScrollsThroughHistoryAndBack() async throws {
        let terminal = try await make((0..<50).map { "\r\n\($0)" }.joined())
        #expect(try await terminal.lines() == ["45", "46", "47", "48", "49"])
        try await terminal.scroll(.by(-3))
        #expect(try await terminal.lines()[0] == "42")
        try await terminal.scroll(.toRow(11))
        #expect(try await terminal.lines()[0] == "10")
        #expect(
            try await terminal.scrollbar()
                == Terminal.Scrollbar(totalRows: 51, firstRow: 11, visibleRows: 5))
        try await terminal.scroll(.toTop)
        #expect(try await terminal.lines()[1] == "0")
        #expect(try await terminal.snapshot().cursor == nil)
        try await terminal.scroll(.toBottom)
        #expect(try await terminal.lines()[4] == "49")
    }

    @Test func titlesAreSafeToShow() async throws {
        #expect(try await make().title() == "")
        #expect(try await make("\u{1b}]2;vim\u{202e} a\u{200b}b\u{7}").title() == "vim ab")
        let long = try await make("\u{1b}]2;" + String(repeating: "x", count: 1500) + "\u{7}")
        #expect(try await long.title().utf8.count <= 200)
    }

    @Test func terminalsShareNothing() async throws {
        let first = try await make()
        let second = try await make()
        // Half of a sequence, a half character, modes, a title, colors and a selection.
        try await first.run(Data("\u{1b}[?2004h\u{1b}[?1h\u{1b}]2;first\u{7}hello\u{1b}[31".utf8))
        try await first.setTheme(
            Terminal.Theme(
                foreground: RGB(1, 2, 3), background: RGB(4, 5, 6), cursor: RGB(7, 8, 9), ansi: []))
        try await first.selectAll()
        try await second.run("mworld")
        #expect(try await second.lines()[0] == "mworld")
        #expect(try await second.snapshot().foreground != RGB(1, 2, 3))
        #expect(try await second.title() == "")
        #expect(try await second.selectedText() == nil)
        #expect(try await second.key(KeyInput(.up)).text == "\u{1b}[A")
        #expect(try await second.paste("x") == .bytes(Data("x")))
        try await first.run("mred")
        let cells = try await first.snapshot().rows[0].cells
        #expect(cells[5].text == "r" && cells[5].foreground != nil)
    }

    @Test func manyTerminalsRunAtOnceAsEachWouldAlone() async throws {
        func screen(_ number: UInt64) async throws -> Snapshot {
            var random = Repeatable(state: number)
            let terminal = try Terminal(size: phone)
            for _ in 0..<40 {
                let letters = (0..<500).map { _ in "a\u{1b}[3\(Int.random(in: 0...7, using: &random))m\r\n界" }
                try await terminal.run(letters.joined())
            }
            return try await terminal.snapshot()
        }
        var alone: [Snapshot] = []
        for number in 0..<4 { alone.append(try await screen(UInt64(number))) }
        let together = try await withThrowingTaskGroup(of: (Int, Snapshot).self) { group in
            for number in 0..<4 {
                group.addTask { (number, try await screen(UInt64(number))) }
            }
            return try await group.reduce(into: [Int: Snapshot]()) { $0[$1.0] = $1.1 }
        }
        for number in 0..<4 { #expect(together[number] == alone[number]) }
    }
}
