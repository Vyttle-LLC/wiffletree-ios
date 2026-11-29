import Foundation
import Testing

@testable import GhosttyTerminal

extension Tests.SelectionTests {
    @Test func draggingSelectsTextThatStaysSelectedAsItScrolls() async throws {
        let terminal = try await make("hello world\r\nsecond")
        try await terminal.pressSelection(x: 1, y: 5, at: .zero)
        #expect(try await terminal.selectedText() == nil)
        #expect(try await terminal.dragSelection(x: 49, y: 5) == .none)
        try await terminal.releaseSelection()
        #expect(try await terminal.selectedText() == "hello")
        #expect(try await terminal.snapshot().rows[0].selected == 0..<5)
        try await terminal.run("\r\n\r\n\r\n\r\nmore")
        #expect(try await terminal.selectedText() == "hello")
        try await terminal.clearSelection()
        #expect(try await terminal.selectedText() == nil)
    }

    @Test func aDoublePressSelectsAWordAndATripleALine() async throws {
        let terminal = try await make("hello world")
        for (at, expected) in [(0, nil), (100, "world"), (200, "hello world")] as [(Int, String?)] {
            try await terminal.pressSelection(x: 75, y: 5, at: .milliseconds(at))
            try await terminal.releaseSelection()
            #expect(try await terminal.selectedText() == expected)
        }
        try await terminal.pressSelection(x: 75, y: 5, at: .seconds(5))
        #expect(try await terminal.selectedText() == nil, "a later press starts over")
    }

    @Test func aSelectionJoinsWrappedLinesAndReachesTheScrollback() async throws {
        let long = String(repeating: "a", count: 30)
        let terminal = try await make("\(long)\r\nb")
        try await terminal.selectAll()
        #expect(try await terminal.selectedText() == "\(long)\nb")
        let history = try await make(String(repeating: "line\r\n", count: 50))
        try await history.selectAll()
        #expect(try await history.selectedText()?.split(separator: "\n").count == 50)
    }

    @Test func aDragOutsideTheGridUsesItsEdgeAndAsksToScroll() async throws {
        let terminal = try await make(String(repeating: "line\r\n", count: 50))
        try await terminal.pressSelection(x: 5, y: 50, at: .zero)
        #expect(try await terminal.dragSelection(x: -500, y: -500) == .up)
        #expect(try await terminal.dragSelection(x: 1e9, y: 1e9) == .down)
        _ = try await terminal.dragSelection(x: .nan, y: .infinity)
    }

    @Test(arguments: ["\u{1b}c", "\u{1b}[?1049h", "\u{1b}[3J\u{1b}[2J", "\r\n"])
    func aDragSurvivesItsStartBeingErasedOrTheScreenReplaced(sequence: String) async throws {
        let terminal = try await make("hello")
        try await terminal.pressSelection(x: 1, y: 5, at: .zero)
        try await terminal.run(String(repeating: sequence, count: 3))
        var narrow = size
        narrow.columns = 3
        _ = try await terminal.resize(narrow)
        _ = try await terminal.dragSelection(x: 25, y: 45)
        try await terminal.releaseSelection()
        _ = try await terminal.selectedText()
        _ = try await terminal.resize(size)
        try await terminal.pressSelection(x: 1, y: 5, at: .seconds(9))
    }

    @Test func aDroppedTerminalTakesItsSelectionWithIt() async throws {
        for _ in 0..<200 {
            let terminal = try await make("hello world")
            try await terminal.pressSelection(x: 1, y: 5, at: .zero)
            _ = try await terminal.dragSelection(x: 49, y: 5)
        }
    }

    @Test func extremeNumbersFromTheViewAreBounded() async throws {
        let terminal = try await make(String(repeating: "line\r\n", count: 50))
        for rows in [Int.min, Int.max] {
            try await terminal.scroll(.by(rows))
            try await terminal.scroll(.toRow(rows))
        }
        var large = size
        (large.cellWidth, large.cellHeight) = (.max, .max)
        let used = try await terminal.resize(large).size
        #expect(used.cellWidth == 1000 && used.cellHeight == 1000)
        try await terminal.run("\u{1b}[?1003h\u{1b}[?1016h")
        let pairs: [(Double, Double)] = [
            (.nan, .nan), (.infinity, -.infinity), (-.greatestFiniteMagnitude, .greatestFiniteMagnitude),
        ]
        for (x, y) in pairs {
            _ = try await terminal.mouse(MouseInput(.move, button: .left, held: true, x: x, y: y))
            for time in [Duration.seconds(Int64.max), .seconds(Int64.min), .nanoseconds(-1)] {
                try await terminal.pressSelection(x: x, y: y, at: time)
            }
            _ = try await terminal.dragSelection(x: y, y: x)
        }
    }
}
