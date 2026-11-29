import Foundation
import Testing

@testable import GhosttyTerminal

extension Tests.HostileOutputTests {
    /// Random bytes, and random parts of real sequences, with every other call mixed in.
    @Test(arguments: 0..<24 as Range<UInt64>)
    func randomOutputNeitherCrashesNorStalls(seed: UInt64) async throws {
        let parts = [
            "\u{1b}[", "\u{1b}]", "\u{1b}_", "\u{1b}P", "\u{1b}\\", "\u{7}", "?", ";", "1", "9999",
            "40", "3", "1049", "2026", "h", "l", "m", "r", "J", "K", "L", "M", "S", "T", "@", "X",
            "b", "8;;http://a.example", "界", "\u{301}", "👩\u{200d}💻", "abc", "\r\n", "\t", "\u{1b}c",
        ]
        var random = Repeatable(state: seed)
        let terminal = try await make(size: phone)
        let start = ContinuousClock.now
        for round in 0..<60 {
            let output =
                round.isMultiple(of: 2)
                ? Data((0..<4096).map { _ in UInt8.random(in: 0...255, using: &random) })
                : Data((0..<1000).map { _ in parts.randomElement(using: &random)! }.joined())
            let replies = try await terminal.run(output)
            #expect(replies.count <= output.count * 64)
            let (x, y) = (Double.random(in: -9...900, using: &random), Double(round * 7))
            switch round % 6 {
            case 0:
                _ = try await terminal.resize(
                    Terminal.Size(
                        columns: .random(in: 1...200, using: &random),
                        rows: .random(in: 1...80, using: &random), cellWidth: 8, cellHeight: 16))
            case 1: try await terminal.scroll(.by(.random(in: -100...100, using: &random)))
            case 2: try await terminal.pressSelection(x: x, y: y, at: .milliseconds(round * 100))
            case 3: _ = try await terminal.dragSelection(x: x, y: y)
            case 4: _ = try await terminal.selectedText()
            default: _ = try await terminal.mouse(MouseInput(.press, button: .left, held: true, x: x, y: y))
            }
            let screen = try await terminal.snapshot()
            #expect(screen.rows.count == (await terminal.size).rows)
            _ = screen.printedLink(column: round, row: 0)
            _ = await terminal.link(column: round, row: 0)
            _ = try await terminal.title()
        }
        #expect(ContinuousClock.now - start < .seconds(30))
        #expect(try await terminal.resident() < 2 * Limits.memoryCeiling)
    }

    @Test(arguments: [
        "\u{1b}[?40;3h", "\u{1b}[?40;3h\u{1b}[?40;3l", "\u{1b}[?1049h\u{1b}[?1049l", "\u{1b}c",
        "\u{1b}#8", "x\u{1b}[65535b", "\u{1b}[999S", "\u{1b}]2;x\u{7}", "hhhh",
    ])
    func feedingKeepsToItsBudgetWithAFullHistory(sequence: String) async throws {
        let terminal = try await make(String(repeating: "line\r\n", count: 60_000), size: phone)
        let output = Data(String(repeating: sequence, count: 3000))
        var (consumed, longest) = (0, Duration.zero)
        while consumed < output.count {
            let start = ContinuousClock.now
            consumed += try await terminal.feed(output.dropFirst(consumed)).consumed
            longest = max(longest, ContinuousClock.now - start)
        }
        // Far above the budget, for a busy machine.
        #expect(longest < .seconds(1))
    }

    @Test func aTerminalDroppedWhileItRunsIsReplacedByAFreshOne() async throws {
        var terminal = try await make("old\u{1b}[?2004h\u{1b}]2;old", size: phone)
        let busy = Data(String(repeating: "line\r\n", count: 400_000))
        let running = Task { [terminal] in _ = try await terminal.feed(busy, budget: .seconds(60)) }
        let old = WeakReference(terminal)
        let start = ContinuousClock.now
        terminal = try await make("new")
        #expect(try await terminal.lines()[0] == "new")
        #expect(try await terminal.title() == "")
        #expect(ContinuousClock.now - start < .seconds(5))
        try await running.value
        #expect(old.terminal == nil)
    }

    @Test @MainActor func feedingDoesNotRunOnTheMainThread() async throws {
        let terminal = try await make(size: phone)
        #expect(await terminal.isOnMainThread() == false)
    }
}

extension Terminal {
    fileprivate func isOnMainThread() -> Bool {
        pthread_main_np() != 0
    }
}

private struct WeakReference {
    weak var terminal: Terminal?

    init(_ terminal: Terminal) {
        self.terminal = terminal
    }
}
