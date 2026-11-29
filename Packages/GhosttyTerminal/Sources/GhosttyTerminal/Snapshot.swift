/// What to draw: a copy of the visible rows, read without the terminal.
public struct Snapshot: Sendable, Equatable {
    /// What changed in the rows and their colors since the last snapshot. The cursor is not part of
    /// it: draw it from every snapshot.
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
        /// Whether the line began in an earlier row.
        public internal(set) var continues = false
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
    /// the rows it wraps over, and is nil when some of them are out of view. A link is returned
    /// whole: one inside another, as in `https://a.example/?to=https://b.example`, is part of it. The
    /// view shows the link before it opens it.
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
        let tapped = before.count
        var start = 0
        while start <= tapped {
            guard Untrusted.afterScheme(word[start...]) != nil else {
                start += 1
                continue
            }
            let end = Self.linkEnd(in: word, from: start)
            if tapped < end {
                return Untrusted.webLink(String(String.UnicodeScalarView(word[start..<end])))
            }
            start = end
        }
        return nil
    }

    /// Where a link that starts in a word ends: before a bracket that closes one opened before the
    /// link, before the quote it is in, and before any punctuation after it.
    private static func linkEnd(in word: [Unicode.Scalar], from start: Int) -> Int {
        let closers: [Unicode.Scalar: Unicode.Scalar] = ["(": ")", "[": "]"]
        let isQuoted = start > 0 && word[start - 1] == "'"
        var open: [Unicode.Scalar] = []
        var end = start
        scan: while end < word.count {
            switch word[end] {
            case let opener where closers[opener] != nil:
                open.append(closers[opener]!)
            case ")", "]":
                guard let matching = open.lastIndex(of: word[end]) else { break scan }
                open.removeSubrange(matching...)
            case "'" where isQuoted:
                break scan
            default: break
            }
            end += 1
        }
        while end > start, trailing.contains(word[end - 1]) { end -= 1 }
        return end
    }

    // The characters no URL may hold, but for brackets and quotes, which `linkEnd` decides on.
    private static let delimiters = Set("\"<>`|{}".unicodeScalars)
    private static let trailing = Set(".,;:!?'".unicodeScalars)

    /// The characters from a cell to the end of its word, not the cell's own, nearest first. Nil
    /// when the word goes on out of view or is longer than a link may be, because a link cut there
    /// could name another host.
    private func wordEnd(from column: Int, _ row: Int, step: Int) -> [Unicode.Scalar]? {
        var (column, row) = (column, row)
        var found: [Unicode.Scalar] = []
        while found.count < Untrusted.longestLink {
            column += step
            if !rows[row].cells.indices.contains(column) {
                let next = row + step
                guard step > 0 ? rows[row].wraps : rows[row].continues else { return found }
                guard rows.indices.contains(next), !rows[next].cells.isEmpty else { return nil }
                row = next
                column = step > 0 ? 0 : rows[row].cells.count - 1
            }
            if rows[row].cells[column].width == .spacer { continue }
            let scalars = scalars(column, row)
            if scalars.isEmpty || scalars.contains(where: Self.ends) { return found }
            found += step > 0 ? scalars : scalars.reversed()
        }
        return nil
    }

    private func scalars(_ column: Int, _ row: Int) -> [Unicode.Scalar] {
        Array(rows[row].cells[column].text.unicodeScalars)
    }

    private static func ends(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || delimiters.contains(scalar)
    }
}
