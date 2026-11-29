import Foundation
import GhosttyVt
import Testing

@testable import GhosttyTerminal

extension Terminal {
    fileprivate func read<T: BitwiseCopyable & Sendable>(
        _ data: GhosttyTerminalData, _ initial: T
    ) throws -> T {
        try engine.get(data, initial)
    }
}

extension Tests.LimitsTests {
    @Test func theLimitsAreTheMacs() {
        #expect(Limits.scrollbackBytes == 10 << 20)
        #expect(Limits.memoryCeiling == 24 << 20)
        #expect(Limits.replyBytes == 64 << 10)
        #expect(Limits.columns == 2...500)
        #expect(Limits.rows == 1...300)
        #expect(Limits.sequenceBytes == 1 << 10)
    }

    @Test func aNewTerminalHasEveryLimitThatCanBeReadBack() async throws {
        let t = try await make()
        #expect(
            try await t.read(GHOSTTY_TERMINAL_DATA_SCROLLBACK_MAX_BYTES, 0)
                == Limits.scrollbackBytes)
        #expect(
            try await t.read(GHOSTTY_TERMINAL_DATA_KITTY_IMAGE_STORAGE_LIMIT, UInt64(1)) == 0)
        #expect(try await !t.read(GHOSTTY_TERMINAL_DATA_KITTY_IMAGE_MEDIUM_FILE, true))
        #expect(try await !t.read(GHOSTTY_TERMINAL_DATA_KITTY_IMAGE_MEDIUM_SHARED_MEM, true))
        #expect(try await t.read(GHOSTTY_TERMINAL_DATA_CLIPBOARD_WRITE_MAX_BYTES, 1) == 0)
        #expect(try await t.read(GHOSTTY_TERMINAL_DATA_CONTINUATION_MAX_BYTES, 1) == 0)
    }

    @Test func scrollbackStaysWithinItsBytes() async throws {
        let terminal = try await make(
            String(repeating: "0123456789\r\n", count: 400_000), size: phone)
        #expect(try await terminal.resident() < Limits.scrollbackBytes * 3 / 2)
        try await terminal.scroll(.toTop)
        #expect(try await terminal.scrollbar().totalRows > 1000)
    }

    @Test func historyIsDroppedAboveTheMemoryCeiling() async throws {
        let terminal = try await make(size: phone)
        let cell = "a" + String(repeating: "\u{301}", count: 64)
        let piece = Data(String(repeating: cell, count: 1000))
        var most = 0
        for _ in 0..<100 {
            try await terminal.run(piece)
            most = max(most, try await terminal.resident())
        }
        // The visible rows stay, so the ceiling can be passed.
        #expect(most < 2 * Limits.memoryCeiling)
        // Scrollback works again afterwards.
        try await terminal.run("\u{1b}c" + String(repeating: "line\r\n", count: 500))
        #expect(try await terminal.scrollbar().totalRows > 400)
    }

    @Test(arguments: [
        "\u{1b}[?40h\u{1b}[?3h", "\u{1b}[8;50;100t", "\u{1b}[?40h\u{1b}[?3h\u{1b}[?3l",
        "\u{1b}[?40;3h", "\u{1b}[?1049h\u{1b}[?40;3h",
    ])
    func aProgramCannotChangeTheSize(sequence: String) async throws {
        let screen = try await make(sequence).snapshot()
        #expect(screen.rows.count == 5 && screen.rows[0].cells.count == 20)
    }

    @Test func columnModeStaysRefused() async throws {
        let terminal = try await make(String(repeating: "line\r\n", count: 500))
        let held = try await terminal.scrollbar().totalRows
        // Saved and restored, and in bytes that arrive separately.
        for byte in "\u{1b}[?40h\u{1b}[?3h\u{1b}[?3l\u{1b}[?40s\u{1b}[?40r\u{1b}[?3h".utf8 {
            try await terminal.run(Data([byte]))
        }
        #expect(try await terminal.scrollbar().totalRows == held)
        for (start, end) in [("", ""), ("\u{1b}[?1049h", "\u{1b}[?1049l")] {
            let terminal = try await make(String(repeating: "line\r\n", count: 500))
            try await terminal.run("\(start)\u{1b}[?40;3h\(end)")
            #expect(try await terminal.scrollbar().totalRows == 5)
        }
    }

    /// Sequences that would read or write something outside the terminal, or put the program's own
    /// words into the shell's input.
    @Test(arguments: [
        "\u{1b}]52;c;aGVsbG8=\u{7}",
        "\u{1b}]52;c;?\u{7}",
        "\u{1b}]52;p;?\u{1b}\\",
        "\u{1b}]5522;type=read;Lg==\u{1b}\\",
        "\u{1b}]5522;type=read:id=EVIL;dGV4dC9wbGFpbg==\u{1b}\\",
        "\u{1b}]5522;type=write:id=EVIL\u{1b}\\\u{1b}]5522;type=wdata:mime=dGV4dC9wbGFpbg==;aGk=\u{1b}\\\u{1b}]5522;type=wdata\u{1b}\\",
        "\u{1b}]1337;Copy=:aGk=\u{7}",
        "\u{1b}]1337;ReportVariable=aGk=\u{7}",
        "\u{1b}]2;EVIL\u{7}\u{1b}[21t",
        "\u{1b}]2;EVIL\u{7}\u{1b}[20t",
        "\u{1b}[14t\u{1b}[16t\u{1b}[18t\u{1b}[19t",
        "EVIL\u{1b}[1;1;1;1;1;10*y",
        "\u{1b}]7501;?\u{1b}\\",
        "\u{1b}]99;i=EVIL:p=?;\u{1b}\\",
        "\u{1b}]72;t=o:x=1;EVIL\u{1b}\\",
        "\u{5}",
        "\u{1b}_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\u{1b}\\",
        "\u{1b}_Gi=1,a=t,t=f;L2V0Yy9wYXNzd2Q=\u{1b}\\",
        "\u{1b}_25a1;s\u{1b}\\",
    ])
    func sequencesThatReachOutsideGetNoAnswer(sequence: String) async throws {
        #expect(try await make().run(sequence).isEmpty)
        // The same a byte at a time.
        let terminal = try await make()
        for byte in sequence.utf8 {
            #expect(try await terminal.run(Data([byte])).isEmpty)
        }
    }

    /// Every answer that is left is a fixed form that cannot hold a line end, so that nothing a
    /// program prints runs as a command.
    @Test(arguments: [
        "\u{1b}[c", "\u{1b}[>c", "\u{1b}[=c", "\u{1b}[5n", "\u{1b}[6n", "\u{1b}[?6n", "\u{1b}[>q",
        "\u{1b}[?996n", "\u{1b}[?2026$p", "\u{1b}[?u", "\u{1b}P$qm\u{1b}\\",
        "\u{1b}P$qEVIL\r\u{1b}\\", "\u{1b}P+q4556494c\u{1b}\\", "\u{1b}P+qEVIL\r\u{1b}\\",
        "\u{1b}]4;1;?\u{7}", "\u{1b}]4;1;EVIL\r\u{7}", "\u{1b}]10;?\u{7}", "\u{1b}]11;?\u{7}",
        "\u{1b}]12;?\u{7}", "\u{1b}]21;EVIL=?\u{7}", "\u{1b}[?4m", "\u{1b}[>4;2m",
        "\u{1b}]66;s=2;EVIL\r\u{7}", "\u{1b}[?2048h", "\u{1b}[?2031h",
    ])
    func noAnswerCanTypeACommand(sequence: String) async throws {
        let reply = try await make().run(sequence)
        #expect(!reply.contains { [0x0d, 0x0a, 0x03, 0x04].contains($0) })
        #expect(!reply.text.contains("EVIL"))
    }

    @Test func answersToAProgramThatNeverReadsAreBounded() async throws {
        let terminal = try await make()
        let asked = Data(String(repeating: "\u{1b}[6n", count: 500_000))
        let fed = try await terminal.feed(asked, budget: .seconds(60))
        #expect(fed.consumed == asked.count)
        #expect(fed.replies.count <= Limits.replyBytes && fed.replies.last == UInt8(ascii: "R"))
        #expect(try await terminal.feed(Data("\u{1b}[6n")).replies.text == "\u{1b}[1;1R")
    }

    @Test func aProgramThatAskedIsToldOfAResize() async throws {
        let terminal = try await make("\u{1b}[?2048h")
        var wide = size
        wide.columns = 40
        #expect(try await terminal.resize(wide).replies.text == "\u{1b}[48;5;40;100;400t")
        #expect(try await terminal.feed(Data("x")).replies.isEmpty)
    }

    @Test(arguments: [
        "\u{1b}]2;", "\u{1b}]8;;http://", "\u{1b}]52;c;", "\u{1b}]5522;", "\u{1b}_G", "\u{1b}P+q",
        "\u{1b}Pq", "\u{1b}[",
    ])
    func oversizedAndUnfinishedSequencesLeaveAWorkingTerminal(start: String) async throws {
        let terminal = try await make(start)
        try await terminal.run(Data(repeating: UInt8(ascii: "9"), count: 4 << 20))
        try await terminal.run("\u{1b}\\\u{18}\u{1b}c\u{1b}[HZ")
        #expect(try await terminal.lines()[0] == "Z")
    }

    @Test func feedingStopsAtItsBudgetAndGoesOnWhereItStopped() async throws {
        let terminal = try await make(size: phone)
        let output = Data((0..<20_000).map { "\($0)\r\n" }.joined())
        var (consumed, calls) = (0, 0)
        while consumed < output.count {
            let fed = try await terminal.feed(output.dropFirst(consumed), budget: .zero)
            #expect(fed.consumed > 0 && fed.consumed <= Limits.pieceBytes)
            consumed += fed.consumed
            calls += 1
        }
        #expect(consumed == output.count && calls > 1)
        #expect(try await terminal.lines()[22] == "19999")
        #expect(try await terminal.feed(Data()).consumed == 0)
    }
}
