import Foundation
internal import GhosttyVt

/// The engine's handles for one terminal, owned by one `Terminal`, which makes every call.
final class Engine {
    private(set) var raw: GhosttyTerminal?
    private(set) var size: Terminal.Size
    let encoders: Encoders
    let gesture: Gesture
    private let replies = ReplyBuffer()

    init(size: Terminal.Size) throws {
        let size = size.clamped
        self.size = size
        encoders = try Encoders()
        gesture = try Gesture()
        try check(ghostty_terminal_new(nil, &raw, UInt16(size.columns), UInt16(size.rows)))
        try applyLimits()
        try setPointer(
            GHOSTTY_TERMINAL_OPT_USERDATA, Unmanaged.passUnretained(replies).toOpaque())
        let keepReply: GhosttyTerminalWritePtyFn = { _, buffer, bytes, count in
            guard let buffer, let bytes else { return }
            Unmanaged<ReplyBuffer>.fromOpaque(buffer).takeUnretainedValue()
                .append(UnsafeBufferPointer(start: bytes, count: count))
        }
        try setPointer(
            GHOSTTY_TERMINAL_OPT_WRITE_PTY, unsafeBitCast(keepReply, to: UnsafeRawPointer.self))
        try resize(size)
    }

    deinit {
        gesture.release(from: raw)
        ghostty_terminal_free(raw)
    }

    func takeReplies() -> Data {
        replies.take()
    }

    func resize(_ size: Terminal.Size) throws {
        let size = size.clamped
        try check(
            ghostty_terminal_resize(
                raw, UInt16(size.columns), UInt16(size.rows),
                UInt32(size.cellWidth), UInt32(size.cellHeight)))
        self.size = size
        encoders.resize(size)
        try enforceMemory()
    }

    /// A program can turn column mode on only with a sequence that ends in `h`, so the bytes are
    /// parsed up to each one.
    func write(_ bytes: UnsafeRawBufferPointer) throws {
        let letter = UInt8(ascii: "h")
        var rest = bytes
        while let start = rest.baseAddress, !rest.isEmpty {
            let found = memchr(start, Int32(letter), rest.count)
            let count = found.map { start.distance(to: UnsafeRawPointer($0)) + 1 } ?? rest.count
            ghostty_terminal_vt_write(raw, start.assumingMemoryBound(to: UInt8.self), count)
            if found != nil {
                try refuseColumnMode()
            }
            rest = UnsafeRawBufferPointer(rebasing: rest[count...])
        }
    }

    /// The view decides the size, so a program cannot allow itself to set the columns (DECCOLM).
    private func refuseColumnMode() throws {
        guard try mode(.allowColumnMode) else { return }
        try set(
            GHOSTTY_TERMINAL_OPT_MODE,
            GhosttyTerminalModeConfig(mode: Mode.allowColumnMode.rawValue, value: false))
    }

    /// One sequence can allow and set the columns at once. The history is then dropped, so that
    /// repeating it does not reflow it each time.
    func restoreSize() throws {
        let columns = try get(GHOSTTY_TERMINAL_DATA_COLS, UInt16(0))
        let rows = try get(GHOSTTY_TERMINAL_DATA_ROWS, UInt16(0))
        if (Int(columns), Int(rows)) != (size.columns, size.rows) {
            try dropHistory()
            try resize(size)
        }
    }

    enum Mode: GhosttyMode {
        case allowColumnMode = 40
        case focusEvents = 1004
        case alternateScroll = 1007
        case bracketedPaste = 2004
    }

    func mode(_ mode: Mode) throws -> Bool {
        let query = GhosttyTerminalModeConfig(mode: mode.rawValue, value: false)
        return try get(GHOSTTY_TERMINAL_DATA_MODE, query).value
    }

    /// A reference to a visible cell. It is valid only until the terminal next changes.
    func visibleCell(column: Int, row: Int) -> GhosttyGridRef? {
        guard let x = UInt16(exactly: column), let y = UInt32(exactly: row) else { return nil }
        var point = GhosttyPoint()
        point.tag = GHOSTTY_POINT_TAG_VIEWPORT
        point.value.coordinate = GhosttyPointCoordinate(x: x, y: y)
        var cell = GhosttyGridRef()
        let result = ghostty_terminal_grid_ref(raw, point, &cell)
        return result == GHOSTTY_SUCCESS ? cell : nil
    }

    /// Reads one value. Every caller passes the type the data is documented to have, with
    /// `initial` as the query when the data takes one, and as the answer when there is no value.
    func get<T: BitwiseCopyable>(_ data: GhosttyTerminalData, _ initial: T) throws -> T {
        var value = initial
        try check(ghostty_terminal_get(raw, data, &value))
        return value
    }

    /// Sets one option. Every caller passes the option's documented type, which the engine copies.
    func set<T: BitwiseCopyable>(_ option: GhosttyTerminalOption, _ value: T) throws {
        var value = value
        try check(ghostty_terminal_set(raw, option, &value))
    }

    func clear(_ option: GhosttyTerminalOption) throws {
        try check(ghostty_terminal_set(raw, option, nil))
    }

    /// Sets an option whose value is itself a pointer, which the engine keeps.
    private func setPointer(_ option: GhosttyTerminalOption, _ pointer: UnsafeRawPointer) throws {
        try check(ghostty_terminal_set(raw, option, pointer))
    }
}

/// Answers for the program, written by the engine's callback while it parses.
private final class ReplyBuffer {
    private static let clipboardReply = Data("\u{1b}]5522;".utf8)
    private var bytes = Data()

    /// Keeps an answer, up to the limit. An answer to a clipboard request is dropped, even the
    /// refusal the engine writes, so that asking tells a program nothing.
    func append(_ reply: UnsafeBufferPointer<UInt8>) {
        guard !reply.starts(with: Self.clipboardReply),
            bytes.count + reply.count <= Limits.replyBytes
        else { return }
        bytes.append(reply)
    }

    func take() -> Data {
        defer { bytes = Data() }
        return bytes
    }
}

extension Terminal.Size {
    var clamped: Self {
        Self(
            columns: columns.clamped(to: Limits.columns),
            rows: rows.clamped(to: Limits.rows),
            cellWidth: cellWidth.clamped(to: Limits.cellPixels),
            cellHeight: cellHeight.clamped(to: Limits.cellPixels))
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
