import Foundation
import Testing

@testable import GhosttyTerminal

extension Tests.LinkTests {
    @Test(arguments: [
        "https://example.com", "HTTP://example.com:8080/a?b=c@d#e", "https://[::1]:3000/",
        "https://exämple.com/ü",
    ])
    func plainWebLinksPass(link: String) {
        #expect(Untrusted.webLink(link) == link)
    }

    @Test(arguments: [
        "file:///System/Applications/Calculator.app",
        "javascript://example.com/%0aalert(1)",
        "ssh://example.com",
        "tel:5551234", "sms:5551234", "wiffletree://terminal",
        "example.com",
        "https://",
        "https:///path",
        "https://:80/",
        "https://bank.example@evil.example/",
        "https://bank.example\\@evil.example/",
        "https://bank.example\\.evil.example/",
        "https://example.com/a b",
        "https://example.com/\u{202e}gpj.exe",
        " https://example.com",
        "https://example.com/\n",
        "https://example.com/\r\n",
        "https://example.com/" + String(repeating: "a", count: 2048),
    ])
    func otherLinksDoNot(link: String) {
        #expect(Untrusted.webLink(link) == nil)
    }

    @Test func titlesLoseControlsAndDeceptiveCharactersAndLength() {
        #expect(Untrusted.title(" vim\u{202e} a\u{9b}\n\u{200b}b\t") == "vim ab")
        #expect(Untrusted.title(String(repeating: "é", count: 500)).unicodeScalars.count == 200)
        #expect(Untrusted.title("日本 👩") == "日本 👩")
    }

    @Test func onlyWebLinksAreReported() async throws {
        let links = [
            "https://example.com/a", "file:///etc/passwd", "javascript:alert(1)",
            "https://bank.example@evil.example",
        ]
        let output = links.map { "\u{1b}]8;;\($0)\u{1b}\\L\u{1b}]8;;\u{1b}\\" }.joined()
        let terminal = try await make(output + "x")
        #expect(await terminal.link(column: 0, row: 0) == "https://example.com/a")
        for column in 1..<20 {
            #expect(await terminal.link(column: column, row: 0) == nil)
        }
        for (column, row) in [(0, 99), (-1, 0), (0, -1), (.max, .max)] {
            #expect(await terminal.link(column: column, row: row) == nil)
        }
        let cells = try await terminal.snapshot().rows[0].cells
        #expect(cells[0].linked && cells[1].linked && !cells[4].linked)
    }

    @Test func aPrintedLinkIsFoundAcrossTheRowsItWrapsOver() async throws {
        let link = "https://device.example/start?code=ABCD-EFGH"
        let terminal = try await make("open \(link). Then")
        let screen = try await terminal.snapshot()
        for (column, row) in [(5, 0), (19, 0), (0, 1), (19, 1), (0, 2), (7, 2)] {
            #expect(screen.printedLink(column: column, row: row) == link, "\(column) \(row)")
        }
        for (column, row) in [(0, 0), (4, 0), (8, 2), (10, 2), (0, 4), (-1, 0), (0, 5), (20, 0)] {
            #expect(screen.printedLink(column: column, row: row) == nil, "\(column) \(row)")
        }
    }

    @Test(arguments: [
        ("(http://a.example)", "http://a.example"),
        ("see:http://a.ex/b.", "http://a.ex/b"),
        ("\"http://a.ex/b,c\"", "http://a.ex/b,c"),
        ("http://a.ex/日本", "http://a.ex/日本"),
        ("http://u@evil.ex", nil),
        ("file://a.ex/etc", nil),
        ("http://", nil),
    ] as [(String, String?)])
    func aPrintedLinkEndsWhereItsTextDoes(text: String, expected: String?) async throws {
        let screen = try await make(text).snapshot()
        #expect(screen.printedLink(column: 9, row: 0) == expected)
    }

    @Test(arguments: [
        ("http://a.ex\u{1b}[C.evil.com", 11),
        ("http://a.ex .evil.com", 11),
        ("\u{1b}[2Khttp://a.ex/x\u{1b}[1;15Hnext", 13),
        ("http://a.ex)bar", 11),
        ("http://a.ex<foo", 11),
        ("<a href=\"http://a.ex\">", 20),
    ])
    func aCellBetweenWordsIsNotPartOfALink(text: String, column: Int) async throws {
        let wide = Terminal.Size(columns: 40, rows: 5, cellWidth: 10, cellHeight: 20)
        let screen = try await make(text, size: wide).snapshot()
        #expect(screen.printedLink(column: column, row: 0) == nil)
        #expect(screen.printedLink(column: column - 1, row: 0)?.hasPrefix("http://a.ex") == true)
    }

    @Test func bothCellsOfAWideCharacterAreInItsLink() async throws {
        let screen = try await make("http://a.ex/日本").snapshot()
        for column in 12..<16 {
            #expect(screen.printedLink(column: column, row: 0) == "http://a.ex/日本")
        }
        #expect(screen.printedLink(column: 16, row: 0) == nil)
        // The blank cell a wide character was wrapped at.
        let wrapped = try await make("http://a.example/xx界").snapshot()
        #expect(wrapped.printedLink(column: 19, row: 0) == nil)
        #expect(wrapped.printedLink(column: 18, row: 0) == "http://a.example/xx界")
    }

    @Test func aPrintedLinkThatGoesOnBelowTheViewIsNotCut() async throws {
        let terminal = try await make("\r\n\r\n\r\nhttp://aaa.example.evil.test/ x")
        try await terminal.run(String(repeating: "\r\n", count: 5))
        try await terminal.scroll(.toTop)
        let cut = try await terminal.snapshot()
        #expect(cut.rows[3].text == "http://aaa.example.e")
        #expect(cut.printedLink(column: 0, row: 3) == "http://aaa.example.evil.test/")
        _ = try await terminal.resize(
            Terminal.Size(columns: 20, rows: 4, cellWidth: 10, cellHeight: 20))
        try await terminal.scroll(.toTop)
        #expect(try await terminal.snapshot().printedLink(column: 0, row: 3) == nil)
    }

    @Test func aPrintedLinkDoesNotReachIntoANewLine() async throws {
        let screen = try await make("http://a.example/abc\r\ndef").snapshot()
        #expect(screen.printedLink(column: 0, row: 0) == "http://a.example/abc")
        #expect(screen.printedLink(column: 0, row: 1) == nil)
    }
}
