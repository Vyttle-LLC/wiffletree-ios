internal import GhosttyVt

/// The visible rows, kept between updates so that only changed rows are read again.
final class Screen {
    /// Codepoints kept of one cell. The engine keeps more, but they only cost drawing time.
    private static let codepointCount = 16

    private var raw: GhosttyRenderState?
    private var rowsIterator: GhosttyRenderStateRowIterator?
    private var cellsIterator: GhosttyRenderStateRowCells?
    private let codepoints = UnsafeMutablePointer<UInt32>.allocate(capacity: codepointCount)
    private var snapshot = Snapshot(
        damage: .everything, rows: [], cursor: nil,
        foreground: RGB(255, 255, 255), background: RGB(0, 0, 0), cursorColor: nil)
    private var palette: [RGB] = []

    init() throws {
        codepoints.initialize(repeating: 0, count: Self.codepointCount)
        try check(ghostty_render_state_new(nil, &raw))
        try check(ghostty_render_state_row_iterator_new(nil, &rowsIterator))
        try check(ghostty_render_state_row_cells_new(nil, &cellsIterator))
    }

    deinit {
        ghostty_render_state_row_cells_free(cellsIterator)
        ghostty_render_state_row_iterator_free(rowsIterator)
        ghostty_render_state_free(raw)
        codepoints.deallocate()
    }

    func update(from engine: Engine) throws -> Snapshot {
        try check(ghostty_render_state_update(raw, engine.raw))
        var dirty = GHOSTTY_RENDER_STATE_DIRTY_FULL
        try get(GHOSTTY_RENDER_STATE_DATA_DIRTY, &dirty)
        snapshot.damage =
            switch dirty {
            case GHOSTTY_RENDER_STATE_DIRTY_FALSE: .nothing
            case GHOSTTY_RENDER_STATE_DIRTY_PARTIAL: .rows
            default: .everything
            }
        let colors = (snapshot.foreground, snapshot.background)
        try readColors()
        // The engine marks no row for these, but every cell with no color of its own shows them.
        if colors != (snapshot.foreground, snapshot.background) {
            snapshot.damage = .everything
        }
        try readCursor()
        try readRows()
        try check(ghostty_render_state_clean(raw))
        return snapshot
    }

    private func readColors() throws {
        var colors = GhosttyRenderStateColors()
        colors.size = MemoryLayout.size(ofValue: colors)
        try get(GHOSTTY_RENDER_STATE_DATA_COLORS, &colors)
        snapshot.foreground = RGB(colors.foreground)
        snapshot.background = RGB(colors.background)
        snapshot.cursorColor = colors.cursor_has_value ? RGB(colors.cursor) : nil
        palette = withUnsafeBytes(of: colors.palette) { bytes in
            bytes.bindMemory(to: GhosttyColorRgb.self).map { RGB($0) }
        }
    }

    private func readCursor() throws {
        var cursor = GhosttyRenderStateCursor()
        cursor.size = MemoryLayout.size(ofValue: cursor)
        try get(GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor)
        guard cursor.visible, cursor.viewport_has_value else {
            snapshot.cursor = nil
            return
        }
        let shape: Snapshot.Cursor.Shape =
            switch cursor.visual_style {
            case GHOSTTY_CURSOR_STYLE_BAR: .bar
            case GHOSTTY_CURSOR_STYLE_UNDERLINE: .underline
            case GHOSTTY_CURSOR_STYLE_BLOCK_HOLLOW: .hollowBlock
            default: .block
            }
        snapshot.cursor = Snapshot.Cursor(
            column: Int(cursor.viewport_x), row: Int(cursor.viewport_y), shape: shape,
            blinking: cursor.blinking, onWideTail: cursor.wide_tail)
    }

    private func readRows() throws {
        var height: UInt16 = 0
        try get(GHOSTTY_RENDER_STATE_DATA_ROWS, &height)
        try get(GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &rowsIterator)
        while snapshot.rows.count < height { snapshot.rows.append(Snapshot.Row()) }
        snapshot.rows.removeLast(snapshot.rows.count - Int(height))
        for index in snapshot.rows.indices {
            guard ghostty_render_state_row_iterator_next(rowsIterator) else { break }
            var dirty = false
            try rowGet(GHOSTTY_RENDER_STATE_ROW_DATA_DIRTY, &dirty)
            let changed =
                switch snapshot.damage {
                case .nothing: false
                case .rows: dirty
                case .everything: true
                }
            if changed {
                snapshot.rows[index] = try readRow()
            } else {
                snapshot.rows[index].changed = false
            }
        }
    }

    private func readRow() throws -> Snapshot.Row {
        var row = Snapshot.Row()
        row.changed = true
        var selected = GhosttyRenderStateRowSelection()
        selected.size = MemoryLayout.size(ofValue: selected)
        if try rowGet(GHOSTTY_RENDER_STATE_ROW_DATA_SELECTION, &selected) {
            row.selected = Int(selected.start_x)..<(Int(selected.end_x) + 1)
        }
        var rawRow: GhosttyRow = 0
        try rowGet(GHOSTTY_RENDER_STATE_ROW_DATA_RAW, &rawRow)
        try check(ghostty_row_get(rawRow, GHOSTTY_ROW_DATA_WRAP, &row.wraps))
        try check(
            ghostty_row_get(rawRow, GHOSTTY_ROW_DATA_WRAP_CONTINUATION, &row.continues))
        try rowGet(GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &cellsIterator)
        while ghostty_render_state_row_cells_next(cellsIterator) {
            row.cells.append(try readCell())
        }
        return row
    }

    private func readCell() throws -> Snapshot.Cell {
        var rawCell: GhosttyCell = 0
        try cellGet(GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &rawCell)
        var style = GhosttyStyle()
        try check(
            ghostty_render_state_row_cells_get(
                cellsIterator, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &style))
        var wide = GHOSTTY_CELL_WIDE_NARROW
        try check(ghostty_cell_get(rawCell, GHOSTTY_CELL_DATA_WIDE, &wide))
        var linked = false
        try check(ghostty_cell_get(rawCell, GHOSTTY_CELL_DATA_HAS_HYPERLINK, &linked))
        return Snapshot.Cell(
            text: try readText(),
            width: wide == GHOSTTY_CELL_WIDE_WIDE
                ? .wide : wide == GHOSTTY_CELL_WIDE_NARROW ? .narrow : .spacer,
            attributes: Snapshot.Attributes(style.flags),
            foreground: try cellColor(GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_FG_COLOR),
            background: try cellColor(GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_BG_COLOR),
            underlineColor: color(style.underline_color),
            linked: linked)
    }

    private func readText() throws -> String {
        var buffer = GhosttyCodepointBuffer(ptr: codepoints, cap: Self.codepointCount, len: 0)
        let result = ghostty_render_state_row_cells_get(
            cellsIterator, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_BUF, &buffer)
        // Too many codepoints fill the buffer with the first of them, which is all that is wanted.
        if result != GHOSTTY_OUT_OF_SPACE {
            try check(result)
        }
        let count = min(buffer.len, Self.codepointCount)
        var text = String.UnicodeScalarView()
        for index in 0..<count {
            if let scalar = Unicode.Scalar(codepoints[index]) { text.append(scalar) }
        }
        return String(text)
    }

    private func cellColor(_ data: GhosttyRenderStateRowCellsData) throws -> RGB? {
        var color = GhosttyColorRgb()
        return try cellGet(data, &color) ? RGB(color) : nil
    }

    private func color(_ color: GhosttyStyleColor) -> RGB? {
        switch GhosttyStyleColorTag(rawValue: .init(color.tag)) {
        case GHOSTTY_STYLE_COLOR_PALETTE: palette[Int(color.value.palette)]
        case GHOSTTY_STYLE_COLOR_RGB: RGB(color.value.rgb)
        default: nil
        }
    }

    // Each reads one value, saying whether there was one. Every caller passes the documented type.

    @discardableResult
    private func get<T: BitwiseCopyable>(_ data: GhosttyRenderStateData, _ out: inout T) throws -> Bool {
        try check(ghostty_render_state_get(raw, data, &out))
    }

    @discardableResult
    private func rowGet<T: BitwiseCopyable>(
        _ data: GhosttyRenderStateRowData, _ out: inout T
    ) throws -> Bool {
        try check(ghostty_render_state_row_get(rowsIterator, data, &out))
    }

    @discardableResult
    private func cellGet<T: BitwiseCopyable>(
        _ data: GhosttyRenderStateRowCellsData, _ out: inout T
    ) throws -> Bool {
        try check(ghostty_render_state_row_cells_get(cellsIterator, data, &out))
    }
}

extension Snapshot.Attributes {
    init(_ flags: GhosttyStyleFlags) {
        func on(_ bit: Int) -> Bool { flags & (1 << bit) != 0 }
        bold = on(0)
        italic = on(1)
        faint = on(2)
        blink = on(3)
        inverse = on(4)
        invisible = on(5)
        strikethrough = on(6)
        overline = on(7)
        underline =
            switch GhosttySgrUnderline(rawValue: .init(flags >> 8 & 7)) {
            case GHOSTTY_SGR_UNDERLINE_SINGLE: .single
            case GHOSTTY_SGR_UNDERLINE_DOUBLE: .double
            case GHOSTTY_SGR_UNDERLINE_CURLY: .curly
            case GHOSTTY_SGR_UNDERLINE_DOTTED: .dotted
            case GHOSTTY_SGR_UNDERLINE_DASHED: .dashed
            default: .none
            }
    }
}
