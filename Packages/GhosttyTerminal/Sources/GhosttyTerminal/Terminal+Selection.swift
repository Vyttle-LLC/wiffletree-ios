internal import GhosttyVt

extension Terminal {
    /// Which way the view should scroll while the finger is held past the edge.
    public enum Autoscroll: Sendable {
        case none, up, down
    }

    /// A press at a point in pixels from the grid's top left. A second at the same place within
    /// half a second selects the word, and a third the line. `at` is a monotonic time.
    public func pressSelection(x: Double, y: Double, at time: Duration) throws {
        let event = engine.gesture.press
        let interval: UInt64 = 500_000_000
        try setEvent(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_REPEAT_INTERVAL_NS, interval)
        try setEvent(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_TIME_NS, time.wholeNanoseconds)
        try setEvent(
            event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_REPEAT_DISTANCE,
            Double(engine.size.cellWidth))
        try place(event, x: x, y: y)
        try install(apply(event))
    }

    /// Extends the selection to a point, and says whether the view should scroll.
    public func dragSelection(x: Double, y: Double) throws -> Autoscroll {
        let event = engine.gesture.drag
        let geometry = GhosttySelectionGestureGeometry(
            columns: UInt32(engine.size.columns), cell_width: UInt32(engine.size.cellWidth),
            padding_left: 0,
            screen_height: UInt32(engine.size.rows * engine.size.cellHeight))
        try setEvent(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_GEOMETRY, geometry)
        try place(event, x: x, y: y)
        try install(apply(event))
        return try autoscroll()
    }

    /// Ends the drag. The selection stays.
    public func releaseSelection() throws {
        _ = try apply(engine.gesture.release)
    }

    public func clearSelection() throws {
        ghostty_selection_gesture_reset(engine.gesture.raw, engine.raw)
        try install(nil)
    }

    /// Selects everything, scrollback included.
    public func selectAll() throws {
        var selection = GhosttySelection()
        if try check(ghostty_terminal_select_all(engine.raw, &selection)) {
            try install(selection)
        }
    }

    /// The selected text as it should be copied: wrapped lines joined, trailing blanks dropped.
    public func selectedText() throws -> String? {
        var selection = GhosttySelection()
        guard
            try check(
                ghostty_terminal_get(engine.raw, GHOSTTY_TERMINAL_DATA_SELECTION, &selection))
        else { return nil }
        var formatter: GhosttyFormatter?
        try check(ghostty_formatter_terminal_new(nil, &formatter, engine.raw))
        defer { ghostty_formatter_free(formatter) }
        var (format, yes) = (GHOSTTY_FORMATTER_FORMAT_PLAIN, true)
        try check(ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_EMIT, &format))
        try check(ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_UNWRAP, &yes))
        try check(ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_TRIM, &yes))
        try check(ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_SELECTION, &selection))
        var text: UnsafeMutablePointer<UInt8>?
        var length = 0
        try check(ghostty_formatter_format_alloc(formatter, nil, &text, &length))
        guard let text else { return "" }
        defer { ghostty_free(nil, text, length) }
        return String(decoding: UnsafeBufferPointer(start: text, count: length), as: UTF8.self)
    }

    /// Gives an event its position, and the visible cell nearest to it.
    private func place(_ event: GhosttySelectionGestureEvent?, x: Double, y: Double) throws {
        let (size, x, y) = (engine.size, bounded(x), bounded(y))
        let column = Int(x / Double(size.cellWidth)).clamped(to: 0...(size.columns - 1))
        let row = Int(y / Double(size.cellHeight)).clamped(to: 0...(size.rows - 1))
        guard let cell = engine.visibleCell(column: column, row: row) else {
            throw TerminalError.refused(0)
        }
        try setEvent(event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_REF, cell)
        try setEvent(
            event, GHOSTTY_SELECTION_GESTURE_EVENT_OPT_POSITION, GhosttySurfacePosition(x: x, y: y))
    }

    private func apply(_ event: GhosttySelectionGestureEvent?) throws -> GhosttySelection? {
        var selection = GhosttySelection()
        let hasValue = try check(
            ghostty_selection_gesture_event(engine.gesture.raw, engine.raw, event, &selection))
        return hasValue ? selection : nil
    }

    /// Makes a selection the terminal's own, which the engine then keeps in place as text scrolls.
    private func install(_ selection: GhosttySelection?) throws {
        if let selection {
            try engine.set(GHOSTTY_TERMINAL_OPT_SELECTION, selection)
        } else {
            try engine.clear(GHOSTTY_TERMINAL_OPT_SELECTION)
        }
    }

    private func autoscroll() throws -> Autoscroll {
        var direction = GHOSTTY_SELECTION_GESTURE_AUTOSCROLL_NONE
        try check(
            ghostty_selection_gesture_get(
                engine.gesture.raw, engine.raw, GHOSTTY_SELECTION_GESTURE_DATA_AUTOSCROLL,
                &direction))
        return switch direction {
        case GHOSTTY_SELECTION_GESTURE_AUTOSCROLL_UP: .up
        case GHOSTTY_SELECTION_GESTURE_AUTOSCROLL_DOWN: .down
        default: .none
        }
    }
}

final class Gesture {
    private(set) var raw: GhosttySelectionGesture?
    private(set) var press: GhosttySelectionGestureEvent?
    private(set) var drag: GhosttySelectionGestureEvent?
    private(set) var release: GhosttySelectionGestureEvent?

    init() throws {
        try check(ghostty_selection_gesture_new(nil, &raw))
        try check(
            ghostty_selection_gesture_event_new(
                nil, &press, GHOSTTY_SELECTION_GESTURE_EVENT_TYPE_PRESS))
        try check(
            ghostty_selection_gesture_event_new(
                nil, &drag, GHOSTTY_SELECTION_GESTURE_EVENT_TYPE_DRAG))
        try check(
            ghostty_selection_gesture_event_new(
                nil, &release, GHOSTTY_SELECTION_GESTURE_EVENT_TYPE_RELEASE))
    }

    /// A gesture still held here was never used with a terminal, because a terminal releases its
    /// gesture before it is freed.
    deinit {
        ghostty_selection_gesture_event_free(press)
        ghostty_selection_gesture_event_free(drag)
        ghostty_selection_gesture_event_free(release)
        ghostty_selection_gesture_free(raw, nil)
    }

    /// Frees what the gesture tracks in `terminal`, which must be live.
    func release(from terminal: GhosttyTerminal?) {
        ghostty_selection_gesture_free(raw, terminal)
        raw = nil
    }
}

/// Sets one event option. Every caller passes the option's documented type, which is copied.
private func setEvent<T: BitwiseCopyable>(
    _ event: GhosttySelectionGestureEvent?, _ option: GhosttySelectionGestureEventOption,
    _ value: T
) throws {
    var value = value
    try check(ghostty_selection_gesture_event_set(event, option, &value))
}

extension Duration {
    /// Nanoseconds, bounded to what the engine's clock can hold.
    fileprivate var wholeNanoseconds: UInt64 {
        let (seconds, attoseconds) = components
        guard seconds >= 0, attoseconds >= 0 else { return 0 }
        let (whole, overflow) = UInt64(seconds).multipliedReportingOverflow(by: 1_000_000_000)
        return overflow ? .max : whole.addingSaturating(UInt64(attoseconds / 1_000_000_000))
    }
}

extension UInt64 {
    fileprivate func addingSaturating(_ other: UInt64) -> UInt64 {
        let (sum, overflow) = addingReportingOverflow(other)
        return overflow ? .max : sum
    }
}
