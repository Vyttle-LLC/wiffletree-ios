internal import GhosttyVt

/// What a program running in the terminal can make the engine hold, do or answer. The values are
/// the Mac's (`crates/ghostty-vt/src/limits.rs` in Vyttle-LLC/wiffletree); change both together.
public enum Limits {
    /// Scrollback the engine keeps, in bytes of its own pages.
    public static let scrollbackBytes = 10 << 20
    /// Above this, the history is dropped, to limit the memory a program's output can hold. It is
    /// not a hard cap, because the visible rows stay.
    public static let memoryCeiling = 24 << 20
    /// Answers returned by one call. A program that asks for more loses the later ones.
    public static let replyBytes = 64 << 10
    /// Grid sizes. Memory for the visible rows follows the grid.
    public static let columns = 2...500
    public static let rows = 1...300

    /// Bytes of an APC sequence the engine buffers.
    static let sequenceBytes = 1 << 10
    /// Output is parsed in pieces of at most this size, with the memory ceiling and the time
    /// budget checked after each. Smaller than the Mac's, because a phone is slower.
    static let pieceBytes = 64
    // The release library is built without overflow checks, so sizes and distances are bounded
    // before they reach it.
    static let cellPixels = 1...1000
    static let scrollRows = -10_000_000...10_000_000
}

extension Engine {
    /// Sets every limit on a new terminal. Options that are off by default are set too, so that a
    /// later release cannot turn one on.
    func applyLimits() throws {
        try set(GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_BYTES, Limits.scrollbackBytes)
        // No images, so no image memory and no reading files or shared memory for them.
        try set(GHOSTTY_TERMINAL_OPT_KITTY_IMAGE_STORAGE_LIMIT, UInt64(0))
        try set(GHOSTTY_TERMINAL_OPT_KITTY_IMAGE_MEDIUM_FILE, false)
        try set(GHOSTTY_TERMINAL_OPT_KITTY_IMAGE_MEDIUM_SHARED_MEM, false)
        try set(GHOSTTY_TERMINAL_OPT_APC_MAX_BYTES, Limits.sequenceBytes)
        try set(GHOSTTY_TERMINAL_OPT_APC_MAX_BYTES_KITTY, Limits.sequenceBytes)
        try set(GHOSTTY_TERMINAL_OPT_GLYPH_PROTOCOL, false)
        try set(GHOSTTY_TERMINAL_OPT_CLIPBOARD_WRITE_MAX_BYTES, 0)
        try set(GHOSTTY_TERMINAL_OPT_UNKNOWN_MAX_BYTES, 0)
        try set(GHOSTTY_TERMINAL_OPT_CONTINUATION_MAX_BYTES, 0)
        // A title or the screen read back as input could type a command.
        try set(GHOSTTY_TERMINAL_OPT_TITLE_REPORT, false)
        try set(GHOSTTY_TERMINAL_OPT_XT_CHECKSUM_REPORT, false)
        // With no callback, the engine ignores the request.
        for option in [
            GHOSTTY_TERMINAL_OPT_KITTY_IMAGE_MEDIUM_TEMP_FILE,
            GHOSTTY_TERMINAL_OPT_CLIPBOARD_READ,
            GHOSTTY_TERMINAL_OPT_CLIPBOARD_WRITE,
            GHOSTTY_TERMINAL_OPT_DESKTOP_NOTIFICATION,
            GHOSTTY_TERMINAL_OPT_ENQUIRY,
            GHOSTTY_TERMINAL_OPT_PROGRAM_STATUS,
            GHOSTTY_TERMINAL_OPT_RESIZE_WINDOW,
            GHOSTTY_TERMINAL_OPT_SIZE,
            GHOSTTY_TERMINAL_OPT_UNKNOWN_SEQUENCE,
        ] {
            try clear(option)
        }
    }

    /// Drops the history when the engine's pages outgrow the ceiling. Looking costs one pass over
    /// the page list, so it is done per piece and not per byte.
    func enforceMemory() throws {
        if try residentBytes() > Limits.memoryCeiling {
            try dropHistory()
        }
    }

    func dropHistory() throws {
        try set(GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_BYTES, 0)
        try set(GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_BYTES, Limits.scrollbackBytes)
    }

    func residentBytes() throws -> UInt64 {
        var usage = GhosttyTerminalMemoryUsage()
        usage.size = MemoryLayout.size(ofValue: usage)
        usage = try get(GHOSTTY_TERMINAL_DATA_MEMORY_USAGE, usage)
        return usage.primary_resident_bytes + usage.alternate_resident_bytes
    }
}
