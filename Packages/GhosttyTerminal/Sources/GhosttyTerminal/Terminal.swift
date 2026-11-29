import Dispatch
import Foundation
internal import GhosttyVt

/// One terminal on Ghostty's engine: its screen, its scrollback and the modes programs set. It
/// draws nothing and starts nothing. Output is untrusted: see `Limits` for what a program running
/// in the terminal cannot do.
///
/// Every call runs on a queue of the terminal's own, never on the main thread. Terminals share
/// nothing, so one that misbehaves can be dropped and made again, even while a call on it runs.
public actor Terminal {
    /// What was parsed of some output, and what the engine answers to it.
    public struct Fed: Sendable, Equatable {
        /// Bytes parsed. The rest is the caller's to feed again.
        public let consumed: Int
        /// Bytes for the program, such as a cursor position report. The caller sends them when it
        /// can and must not wait to: a program that asks may never read.
        public let replies: Data
    }

    public struct Resized: Sendable, Equatable {
        /// The size used, which is within `Limits`, for the shell.
        public let size: Size
        /// Bytes for a program that asked to be told of a resize.
        public let replies: Data
    }

    public struct Size: Sendable, Equatable {
        public var columns: Int
        public var rows: Int
        /// The size of a cell in pixels.
        public var cellWidth: Int
        public var cellHeight: Int

        public init(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {
            self.columns = columns
            self.rows = rows
            self.cellWidth = cellWidth
            self.cellHeight = cellHeight
        }
    }

    /// The colors a program starts with. It can change them for its own output.
    public struct Theme: Sendable, Equatable {
        public var foreground: RGB
        public var background: RGB
        public var cursor: RGB
        /// The first 16 colors of the palette.
        public var ansi: [RGB]

        public init(foreground: RGB, background: RGB, cursor: RGB, ansi: [RGB]) {
            self.foreground = foreground
            self.background = background
            self.cursor = cursor
            self.ansi = ansi
        }
    }

    public enum Scroll: Sendable, Equatable {
        /// Rows, up when negative.
        case by(Int)
        case toRow(Int)
        case toTop
        case toBottom
    }

    public struct Scrollbar: Sendable, Equatable {
        public let totalRows: Int
        public let firstRow: Int
        public let visibleRows: Int
    }

    let engine: Engine
    private let screen: Screen
    // Not the shared pool, so that a slow terminal holds up nothing else.
    private let queue = DispatchSerialQueue(label: "com.vyttle.wiffletree.terminal")

    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    /// The version of the linked engine.
    public static var engineVersion: String {
        String(cString: ghostty_version())
    }

    public init(size: Size) throws {
        engine = try Engine(size: size)
        screen = try Screen()
    }

    /// Parses output from the shell, in small pieces until all of it is parsed or the budget is
    /// spent. At least one piece is parsed each time, so feeding the rest again always ends.
    public func feed(_ output: Data, budget: Duration = .milliseconds(8)) throws -> Fed {
        let deadline = ContinuousClock.now + budget
        var consumed = 0
        try output.withUnsafeBytes { bytes in
            while consumed < bytes.count {
                let end = min(consumed + Limits.pieceBytes, bytes.count)
                try engine.write(UnsafeRawBufferPointer(rebasing: bytes[consumed..<end]))
                try engine.enforceMemory()
                consumed = end
                if ContinuousClock.now >= deadline { break }
            }
        }
        try engine.restoreSize()
        return Fed(consumed: consumed, replies: engine.takeReplies())
    }

    public func resize(_ size: Size) throws -> Resized {
        try engine.resize(size)
        return Resized(size: engine.size, replies: engine.takeReplies())
    }

    public var size: Size {
        engine.size
    }

    /// What to draw now, and what changed since the last snapshot. A snapshot takes the changes,
    /// so a terminal belongs to one view.
    public func snapshot() throws -> Snapshot {
        try screen.update(from: engine)
    }

    public func setTheme(_ theme: Theme) throws {
        var palette = [GhosttyColorRgb](repeating: GhosttyColorRgb(), count: 256)
        ghostty_color_palette_default(&palette)
        for (index, color) in theme.ansi.prefix(16).enumerated() {
            palette[index] = GhosttyColorRgb(color)
        }
        for (option, color) in [
            (GHOSTTY_TERMINAL_OPT_COLOR_FOREGROUND, theme.foreground),
            (GHOSTTY_TERMINAL_OPT_COLOR_BACKGROUND, theme.background),
            (GHOSTTY_TERMINAL_OPT_COLOR_CURSOR, theme.cursor),
        ] {
            try engine.set(option, GhosttyColorRgb(color))
        }
        try check(ghostty_terminal_set(engine.raw, GHOSTTY_TERMINAL_OPT_COLOR_PALETTE, palette))
    }

    public func scroll(_ scroll: Scroll) throws {
        var behavior = GhosttyTerminalScrollViewport()
        switch scroll {
        case .by(let rows):
            behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA
            behavior.value.delta = rows.clamped(to: Limits.scrollRows)
        case .toRow(let row):
            behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_ROW
            behavior.value.row = max(row, 0)
        case .toTop:
            behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_TOP
        case .toBottom:
            behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_BOTTOM
        }
        try check(ghostty_terminal_scroll_viewport(engine.raw, behavior))
    }

    public func scrollbar() throws -> Scrollbar {
        let bar = try engine.get(GHOSTTY_TERMINAL_DATA_SCROLLBAR, GhosttyTerminalScrollbar())
        return Scrollbar(
            totalRows: Int(clamping: bar.total), firstRow: Int(clamping: bar.offset),
            visibleRows: Int(clamping: bar.len))
    }

    /// The title the program set, made safe to show. Empty when it set none.
    public func title() throws -> String {
        let title = try engine.get(GHOSTTY_TERMINAL_DATA_TITLE, GhosttyString())
        guard let start = title.ptr else { return "" }
        let bytes = UnsafeBufferPointer(start: start, count: title.len)
        return Untrusted.title(String(decoding: bytes, as: UTF8.self))
    }

    /// The `http` or `https` link (OSC 8) under a visible cell, if any. For a link printed as plain
    /// text, ask the snapshot.
    public func link(column: Int, row: Int) -> String? {
        guard var cell = engine.visibleCell(column: column, row: row) else { return nil }
        var bytes = [UInt8](repeating: 0, count: Untrusted.longestLink)
        var length = 0
        let result = ghostty_grid_ref_hyperlink_uri(&cell, &bytes, bytes.count, &length)
        guard result == GHOSTTY_SUCCESS, length <= bytes.count,
            let link = String(validating: bytes[..<length], as: UTF8.self)
        else { return nil }
        return Untrusted.webLink(link)
    }

    /// Whether the program asked for mouse events, which then go to it instead of selecting.
    public func wantsMouse() throws -> Bool {
        try engine.get(GHOSTTY_TERMINAL_DATA_MOUSE_TRACKING, false)
    }

    /// Whether scrolling sends arrow keys, as in a pager on the alternate screen.
    public func scrollingSendsArrows() throws -> Bool {
        let active = try engine.get(
            GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, GHOSTTY_TERMINAL_SCREEN_PRIMARY)
        return try active == GHOSTTY_TERMINAL_SCREEN_ALTERNATE && engine.mode(.alternateScroll)
    }
}

public struct RGB: Sendable, Hashable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    public init(_ red: UInt8, _ green: UInt8, _ blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

extension RGB {
    init(_ color: GhosttyColorRgb) {
        self.init(color.r, color.g, color.b)
    }
}

extension GhosttyColorRgb {
    init(_ color: RGB) {
        self.init(r: color.red, g: color.green, b: color.blue)
    }
}
