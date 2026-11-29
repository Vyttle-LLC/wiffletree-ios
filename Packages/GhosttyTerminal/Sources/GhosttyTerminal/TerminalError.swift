internal import GhosttyVt

/// Why the engine could not do something. A terminal that threw is best dropped and made again.
public enum TerminalError: Error, Equatable {
    case outOfMemory
    /// The engine refused a call, which for a fixed call from this package is a bug in it.
    case refused(Int)
}

/// Passes a successful result, and says whether there was a value.
@discardableResult
func check(_ result: GhosttyResult) throws -> Bool {
    switch result {
    case GHOSTTY_SUCCESS: true
    case GHOSTTY_NO_VALUE: false
    case GHOSTTY_OUT_OF_MEMORY: throw TerminalError.outOfMemory
    default: throw TerminalError.refused(Int(result.rawValue))
    }
}
