import Foundation

/// A coordinator's Markdown as blocks: paragraphs, headings, bullet and numbered lists nested by
/// indentation, fenced code, block quotes, rules and tables. Each block's text keeps its inline
/// Markdown (emphasis, code and links) for the view to draw.
public indirect enum MarkdownBlock: Equatable, Sendable {
    case paragraph(String)
    case heading(String)
    /// A list item with its marker, "•" or a number such as "2.", and how deep it is nested,
    /// from 0 for an item at the list's own level.
    case item(marker: String, text: String, depth: Int)
    case code(String)
    case quote([MarkdownBlock])
    case rule
    case table(MarkdownTable)

    public static func parse(_ source: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var code: [String]?
        var quote: [String] = []
        /// The indentation of each list item the next item may nest under, outermost first.
        var listIndents: [Int] = []

        func endParagraph() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        func endQuote() {
            if !quote.isEmpty { blocks.append(.quote(parse(quote.joined(separator: "\n")))) }
            quote = []
        }
        func startBlock(inList: Bool = false) {
            endParagraph()
            endQuote()
            if !inList { listIndents = [] }
        }
        func item(marker: String, text: Substring, indent: Int) {
            startBlock(inList: true)
            listIndents.removeAll { $0 >= indent }
            blocks.append(.item(marker: marker, text: String(text), depth: listIndents.count))
            listIndents.append(indent)
        }

        let lines = source.components(separatedBy: .newlines)
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let lines = code {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    code = nil
                } else {
                    startBlock()
                    code = []
                }
            } else if code != nil {
                code?.append(line)
            } else if let quoted = trimmed.firstMatch(of: #/^> ?(.*)$/#) {
                endParagraph()
                listIndents = []
                quote.append(String(quoted.1))
            } else if trimmed.isEmpty {
                endParagraph()
                endQuote()
            } else if let heading = trimmed.firstMatch(of: #/^#{1,6}\s+(.*)$/#) {
                startBlock()
                blocks.append(.heading(String(heading.1)))
            } else if trimmed.wholeMatch(of: #/(?:-[ \t]*){3,}|(?:\*[ \t]*){3,}|(?:_[ \t]*){3,}/#) != nil {
                startBlock()
                blocks.append(.rule)
            } else if let bullet = trimmed.firstMatch(of: #/^[-*+]\s+(.*)$/#) {
                item(marker: "•", text: bullet.1, indent: indentation(of: line))
            } else if let numbered = trimmed.firstMatch(of: #/^(\d+)[.)]\s+(.*)$/#) {
                item(marker: "\(numbered.1).", text: numbered.2, indent: indentation(of: line))
            } else if index < lines.count, let table = MarkdownTable(header: trimmed, delimiter: lines[index]) {
                startBlock()
                var table = table
                index += 1
                while index < lines.count, MarkdownTable.isRow(lines[index]) {
                    table.append(row: lines[index])
                    index += 1
                }
                blocks.append(.table(table))
            } else {
                endQuote()
                listIndents = []
                paragraph.append(trimmed)
            }
        }
        if let lines = code { blocks.append(.code(lines.joined(separator: "\n"))) }
        endParagraph()
        endQuote()
        return blocks
    }

    /// The columns a line is indented by, counting a tab as four.
    private static func indentation(of line: String) -> Int {
        line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }
}

/// A Markdown table: a header row, a delimiter row such as `|---|:--:|`, then body rows, each
/// with as many cells as the header. Cells keep their inline Markdown; alignment is ignored.
public struct MarkdownTable: Equatable, Sendable {
    public let header: [String]
    public private(set) var rows: [[String]] = []

    /// A body row's cell under a header, as a wide table's card lists it.
    public struct Field: Equatable, Sendable {
        public let header: String
        public let value: String
    }

    /// Whether the table is narrow enough, up to three columns, to draw as a grid; a wider one
    /// becomes a card per row.
    public var isGrid: Bool { header.count <= 3 }

    /// The table a header line and the delimiter line after it begin; nil when they are not one.
    init?(header: String, delimiter: String) {
        guard Self.isRow(header), Self.isRow(delimiter) else { return nil }
        let headerCells = Self.cells(of: header)
        let delimiterCells = Self.cells(of: delimiter)
        guard headerCells.count == delimiterCells.count,
              delimiterCells.allSatisfy({ $0.wholeMatch(of: #/:?-+:?/#) != nil })
        else { return nil }
        self.header = headerCells
    }

    public init(header: [String], rows: [[String]]) {
        self.header = header
        self.rows = rows
    }

    /// The row's cells after the first, which titles its card, leaving out empty ones and "—".
    public func fields(of row: [String]) -> [Field] {
        zip(header, row).dropFirst()
            .filter { !$0.1.isEmpty && $0.1 != "—" }
            .map { Field(header: $0.0, value: $0.1) }
    }

    /// Adds a body row, padded with empty cells or cut to the header's width.
    mutating func append(row line: String) {
        let cells = Self.cells(of: line)
        rows.append(Array(cells.prefix(header.count)) + Array(repeating: "", count: max(0, header.count - cells.count)))
    }

    static func isRow(_ line: String) -> Bool {
        !line.trimmingCharacters(in: .whitespaces).isEmpty && !separators(in: Substring(line)).isEmpty
    }

    /// The trimmed cells of a row, split on each `|` that is neither escaped nor in a code span,
    /// without the row's outer pipes. An escaped `\|` reads as `|`.
    static func cells(of line: String) -> [String] {
        let row = Substring(line.trimmingCharacters(in: .whitespaces))
        var separators = separators(in: row)
        var start = row.startIndex
        var end = row.endIndex
        if separators.first == row.startIndex {
            start = row.index(after: separators.removeFirst())
        }
        if let last = separators.last, row.index(after: last) == row.endIndex {
            end = separators.removeLast()
        }
        var cells: [String] = []
        for separator in separators + [end] {
            cells.append(row[start..<separator].replacing("\\|", with: "|").trimmingCharacters(in: .whitespaces))
            start = separator < row.endIndex ? row.index(after: separator) : separator
        }
        return cells
    }

    /// Where each cell-separating `|` is in the row.
    private static func separators(in row: Substring) -> [String.Index] {
        var separators: [String.Index] = []
        var at = row.startIndex
        while at < row.endIndex {
            switch row[at] {
            case "\\":
                at = row.index(at, offsetBy: 2, limitedBy: row.endIndex) ?? row.endIndex
            case "`":
                at = codeSpanEnd(row[at...])
            case "|":
                separators.append(at)
                at = row.index(after: at)
            default:
                at = row.index(after: at)
            }
        }
        return separators
    }

    /// The end of the code span starting `text`, or of its opening backticks when no run of as
    /// many closes it.
    private static func codeSpanEnd(_ text: Substring) -> String.Index {
        let ticks = text.prefix { $0 == "`" }
        var search = ticks.endIndex
        while let close = text[search...].firstIndex(of: "`") {
            let run = text[close...].prefix { $0 == "`" }
            if run.count == ticks.count { return run.endIndex }
            search = run.endIndex
        }
        return ticks.endIndex
    }
}
