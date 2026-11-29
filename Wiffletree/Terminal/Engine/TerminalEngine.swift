import Foundation
import GhosttyTerminal

/// What the screen asks of a terminal's engine, in the order asked.
enum TerminalRequest: Sendable, Equatable {
    case key(KeyInput)
    case paste(String, confirmed: Bool)
    /// A tap on a cell: a link to show, or a click for a program that takes the mouse.
    case tap(column: Int, row: Int, x: Double, y: Double)
    /// The link under a cell, if any.
    case link(column: Int, row: Int)
    /// Rows, up when negative, at a point for a program that takes the mouse.
    case scroll(Int, x: Double, y: Double)
    case selectWord(x: Double, y: Double)
    case extendSelection(x: Double, y: Double)
    case endSelection
    case clearSelection
    case selectAll
    case copy

    /// Something the person types, which must not reach anyone else's session.
    static func text(_ text: String) -> TerminalRequest { .key(KeyInput(text: text)) }
}

/// What a request led to.
enum TerminalOutcome: Sendable, Equatable {
    case nothing
    /// Bytes for the shell.
    case input(Data)
    /// The paste could run a command: ask before sending it again, confirmed.
    case confirmPaste(String)
    case copied(String)
    case link(String)
}

/// A finished copy of the screen: all a view ever draws from.
struct TerminalFrame: Sendable, Equatable {
    /// The cells of one link printed as plain text, by row.
    struct Link: Sendable, Equatable {
        let destination: String
        let cells: [Int: Range<Int>]
    }

    let screen: GhosttyTerminal.Snapshot
    let size: Terminal.Size
    let wantsMouse: Bool
    let links: [Link]
}

/// A terminal's engine, so that tests can stand in one that blocks or fails. Only its worker calls
/// it, never the main thread.
protocol TerminalEngine: Sendable {
    /// Parses some of `output`, at least one piece, and says how much and what it answers.
    func feed(_ output: Data) async throws -> (consumed: Int, replies: Data)
    func apply(_ request: TerminalRequest) async throws -> TerminalOutcome
    /// Returns what it answers a program that asked to be told.
    func resize(_ size: Terminal.Size) async throws -> Data
    func frame() async throws -> TerminalFrame
}

/// Ghostty's engine, whose calls run on a queue of its own.
actor GhosttyEngine: TerminalEngine {
    private let terminal: Terminal
    /// The screen last published: a tap is on what the person sees.
    private var shown: GhosttyTerminal.Snapshot?

    init(size: Terminal.Size) async throws {
        terminal = try Terminal(size: size)
        try await terminal.setTheme(.tidal)
    }

    func feed(_ output: Data) async throws -> (consumed: Int, replies: Data) {
        let fed = try await terminal.feed(output)
        return (fed.consumed, fed.replies)
    }

    func resize(_ size: Terminal.Size) async throws -> Data {
        try await terminal.resize(size).replies
    }

    func frame() async throws -> TerminalFrame {
        let screen = try await terminal.snapshot()
        shown = screen
        return TerminalFrame(
            screen: screen, size: await terminal.size, wantsMouse: try await terminal.wantsMouse(), links: screen.printedLinks)
    }

    func apply(_ request: TerminalRequest) async throws -> TerminalOutcome {
        switch request {
        case .key(let key):
            return try await typed(terminal.key(key))
        // Whatever the program brackets: what it prints must not decide whether the person is asked.
        case .paste(let text, confirmed: false) where text.contains(where: \.isNewline):
            return .confirmPaste(text)
        case .paste(let text, confirmed: false):
            return switch try await terminal.paste(text) {
            case .bytes(let bytes): try await typed(bytes)
            case .needsConfirmation: .confirmPaste(text)
            }
        case .paste(let text, confirmed: true):
            return try await typed(terminal.pasteAnyway(text))
        case .tap(let column, let row, let x, let y):
            return try await tap(column: column, row: row, x: x, y: y)
        case .link(let column, let row):
            return await terminal.link(column: column, row: row).map(TerminalOutcome.link) ?? .nothing
        case .scroll(let rows, let x, let y):
            return try await scroll(rows, x: x, y: y)
        case .selectWord(let x, let y):
            // Twice at one place within half a second selects the word.
            try await terminal.clearSelection()
            let now = Duration.nanoseconds(Int64(DispatchTime.now().uptimeNanoseconds))
            try await terminal.pressSelection(x: x, y: y, at: now)
            try await terminal.pressSelection(x: x, y: y, at: now)
        case .extendSelection(let x, let y):
            switch try await terminal.dragSelection(x: x, y: y) {
            case .none: break
            case .up: try await terminal.scroll(.by(-1))
            case .down: try await terminal.scroll(.by(1))
            }
        case .endSelection: try await terminal.releaseSelection()
        case .clearSelection: try await terminal.clearSelection()
        case .selectAll: try await terminal.selectAll()
        case .copy:
            if let text = try await terminal.selectedText(), !text.isEmpty { return .copied(text) }
        }
        return .nothing
    }

    /// Typing shows where it goes.
    private func typed(_ bytes: Data) async throws -> TerminalOutcome {
        if !bytes.isEmpty { try await terminal.scroll(.toBottom) }
        return bytes.isEmpty ? .nothing : .input(bytes)
    }

    private func tap(column: Int, row: Int, x: Double, y: Double) async throws -> TerminalOutcome {
        try await terminal.clearSelection()
        if let link = await terminal.link(column: column, row: row) { return .link(link) }
        if let link = shown?.printedLink(column: column, row: row) { return .link(link) }
        guard try await terminal.wantsMouse() else { return .nothing }
        var bytes = try await terminal.mouse(MouseInput(.press, button: .left, held: true, x: x, y: y))
        bytes += try await terminal.mouse(MouseInput(.release, button: .left, held: false, x: x, y: y))
        return bytes.isEmpty ? .nothing : .input(bytes)
    }

    private func scroll(_ rows: Int, x: Double, y: Double) async throws -> TerminalOutcome {
        let times = min(abs(rows), Limits.rows.upperBound)
        var bytes = Data()
        if try await terminal.wantsMouse() {
            let turn = MouseInput(.press, button: rows < 0 ? .wheelUp : .wheelDown, held: false, x: x, y: y)
            for _ in 0..<times { bytes += try await terminal.mouse(turn) }
        } else if try await terminal.scrollingSendsArrows() {
            for _ in 0..<times { bytes += try await terminal.key(KeyInput(rows < 0 ? .up : .down)) }
        } else {
            try await terminal.scroll(.by(rows))
        }
        return bytes.isEmpty ? .nothing : .input(bytes)
    }
}

extension Terminal.Theme {
    /// Tidal dark, as on the Mac.
    static let tidal = Terminal.Theme(
        foreground: RGB(hex: 0xF3F2ED), background: RGB(hex: 0x1A262D), cursor: RGB(hex: 0xF3F2ED),
        ansi: [
            0x22373E, 0xFFA6B8, 0xA0CBB0, 0xE4C17A, 0x9AC4D8, 0xD9B8DE, 0x86C1BC, 0xD5DAD6,
            0x829B99, 0xFFC2CE, 0xBFE0CB, 0xF0D6A3, 0xBCDCEB, 0xE8D0EC, 0xAADAD5, 0xF3F2ED
        ].map(RGB.init(hex:)))
}

extension RGB {
    init(hex: UInt32) {
        self.init(UInt8(hex >> 16 & 0xFF), UInt8(hex >> 8 & 0xFF), UInt8(hex & 0xFF))
    }
}

extension GhosttyTerminal.Snapshot {
    /// More than these are not marked, but are still found by a tap.
    private static let mostLinks = 50
    /// Looks for a link are dear in a screen made to have many.
    private static let mostLooks = 200

    /// The links printed as plain text, each with its cells. Looked for where one begins only, so
    /// that a screen full of them costs little.
    var printedLinks: [TerminalFrame.Link] {
        var links: [TerminalFrame.Link] = []
        var looks = 0
        for (index, row) in rows.enumerated() {
            var column = 0
            while column < row.cells.count {
                defer { column += 1 }
                guard begins(row.cells, at: column), looks < Self.mostLooks, links.count < Self.mostLinks else { continue }
                // Part of the one before.
                if links.contains(where: { $0.cells[index]?.contains(column) == true }) { continue }
                looks += 1
                guard let destination = printedLink(column: column, row: index) else { continue }
                links.append(TerminalFrame.Link(destination: destination, cells: cells(of: destination, from: column, index)))
            }
        }
        return links
    }

    private func begins(_ cells: [Cell], at column: Int) -> Bool {
        guard column + 7 <= cells.count, cells[column].text == "h" || cells[column].text == "H" else { return false }
        let start = cells[column..<min(column + 8, cells.count)].map { $0.text.lowercased() }.joined()
        return start.hasPrefix("http://") || start.hasPrefix("https://")
    }

    private func cells(of link: String, from column: Int, _ row: Int) -> [Int: Range<Int>] {
        var (column, row, left) = (column, row, link.unicodeScalars.count)
        var found: [Int: Range<Int>] = [:]
        while left > 0, rows.indices.contains(row) {
            let start = column
            while left > 0, column < rows[row].cells.count {
                left -= rows[row].cells[column].text.unicodeScalars.count
                column += 1
            }
            found[row] = start..<column
            (column, row) = (0, row + 1)
        }
        return found
    }
}

/// Holds nothing typed or shown in what a log or a dump prints.
extension TerminalFrame: CustomStringConvertible, CustomReflectable {
    var description: String { "TerminalFrame" }
    var customMirror: Mirror { Mirror(self, children: []) }
}

extension TerminalRequest: CustomStringConvertible, CustomReflectable {
    var description: String { "TerminalRequest" }
    var customMirror: Mirror { Mirror(self, children: []) }
}

extension TerminalOutcome: CustomStringConvertible, CustomReflectable {
    var description: String { "TerminalOutcome" }
    var customMirror: Mirror { Mirror(self, children: []) }
}
