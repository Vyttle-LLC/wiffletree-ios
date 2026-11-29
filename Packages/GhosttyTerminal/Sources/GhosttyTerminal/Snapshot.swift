/// What to draw: a copy of the visible rows, read without the terminal.
public struct Snapshot: Sendable, Equatable {
    /// What changed since the last snapshot.
    public enum Damage: Sendable {
        case nothing
        /// The rows marked as changed.
        case rows
        case everything
    }

    public internal(set) var damage: Damage
    public internal(set) var rows: [Row]
    /// Nil while hidden or scrolled out of view.
    public internal(set) var cursor: Cursor?
    public internal(set) var foreground: RGB
    public internal(set) var background: RGB
    public internal(set) var cursorColor: RGB?

    public struct Row: Sendable, Equatable {
        public internal(set) var cells: [Cell] = []
        /// The selected columns.
        public internal(set) var selected: Range<Int>?
        /// Whether the line goes on in the next row.
        public internal(set) var wraps = false
        /// Whether it changed since the last snapshot.
        public internal(set) var changed = false

        /// What the row's cells hold, for VoiceOver and tests.
        public var text: String {
            cells.map(\.text).joined()
        }
    }

    public struct Cell: Sendable, Equatable {
        public enum Width: Sendable {
            case narrow
            /// The first of a wide character's two cells, which holds its text.
            case wide
            /// A cell that holds nothing: a wide character's second, or the end of a row one was
            /// wrapped at.
            case spacer
        }

        /// Empty for a blank cell.
        public internal(set) var text: String
        public internal(set) var width: Width
        public internal(set) var attributes: Attributes
        /// Nil for the screen's own color.
        public internal(set) var foreground: RGB?
        public internal(set) var background: RGB?
        public internal(set) var underlineColor: RGB?
        /// Whether the cell is part of an OSC 8 link; ask `Terminal.link` for it.
        public internal(set) var linked: Bool
    }

    public enum Underline: Sendable {
        case none, single, double, curly, dotted, dashed
    }

    public struct Attributes: Sendable, Equatable {
        public internal(set) var bold = false
        public internal(set) var italic = false
        public internal(set) var faint = false
        public internal(set) var blink = false
        public internal(set) var inverse = false
        public internal(set) var invisible = false
        public internal(set) var strikethrough = false
        public internal(set) var overline = false
        public internal(set) var underline = Underline.none
    }

    public struct Cursor: Sendable, Equatable {
        public enum Shape: Sendable {
            case block, hollowBlock, bar, underline
        }

        public internal(set) var column: Int
        public internal(set) var row: Int
        public internal(set) var shape: Shape
        public internal(set) var blinking: Bool
        /// Whether it is on the second cell of a wide character.
        public internal(set) var onWideTail: Bool
    }
}

extension Snapshot {
    /// The `http` or `https` link printed as plain text under a cell, if any. It is followed across
    /// the visible rows it wraps over.
    public func printedLink(column: Int, row: Int) -> String? {
        guard rows.indices.contains(row), rows[row].cells.indices.contains(column) else {
            return nil
        }
        let cells = rows[row].cells
        // A wide character's second cell stands for its first.
        let isTail = column > 0 && cells[column].width == .spacer && cells[column - 1].width == .wide
        let column = isTail ? column - 1 : column
        let own = scalars(column, row)
        if own.isEmpty || own.contains(where: Self.ends) { return nil }
        guard let before = wordEnd(from: column, row, step: -1),
            let after = wordEnd(from: column, row, step: 1)
        else { return nil }
        let word = before.reversed() + own + after
        // A link may follow text with no space between, as in `(https://example.com)`.
        let tapped = before.count
        var start: Int?
        for index in word.indices.reversed() where index <= tapped {
            if Untrusted.afterScheme(word[index...]) != nil {
                start = index
                break
            }
        }
        guard let start else { return nil }
        let end = word[start...].lastIndex { !Self.trailing.contains($0) } ?? start
        guard tapped <= end else { return nil }
        return Untrusted.webLink(String(String.UnicodeScalarView(word[start...end])))
    }

    private static let delimiters = Set("\"'<>`|{}[]()".unicodeScalars)
    private static let trailing = Set(".,;:!?".unicodeScalars)

    /// The characters from a cell to the end of its word, not the cell's own, nearest first. At
    /// most as many as a link may have. Nil when the word goes on below the view, because a link cut
    /// there could name another host.
    private func wordEnd(from column: Int, _ row: Int, step: Int) -> [Unicode.Scalar]? {
        var (column, row) = (column, row)
        var found: [Unicode.Scalar] = []
        while found.count < Untrusted.longestLink {
            column += step
            if !rows[row].cells.indices.contains(column) {
                let next = row + step
                if next == rows.endIndex, rows[row].wraps { return nil }
                guard rows.indices.contains(next), rows[min(row, next)].wraps else { break }
                row = next
                column = step > 0 ? 0 : rows[row].cells.count - 1
                guard rows[row].cells.indices.contains(column) else { break }
            }
            if rows[row].cells[column].width == .spacer { continue }
            let scalars = scalars(column, row)
            if scalars.isEmpty || scalars.contains(where: Self.ends) { break }
            found += step > 0 ? scalars : scalars.reversed()
        }
        return found
    }

    private func scalars(_ column: Int, _ row: Int) -> [Unicode.Scalar] {
        Array(rows[row].cells[column].text.unicodeScalars)
    }

    private static func ends(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || delimiters.contains(scalar)
    }
}
