import Foundation
internal import GhosttyVt

extension Terminal {
    public enum Pasted: Sendable, Equatable {
        /// Bytes to send to the program.
        case bytes(Data)
        /// The text could run a command as it is pasted. Ask the human, then call `pasteAnyway`.
        case needsConfirmation
    }

    /// Pasted text as the program expects it. Text of more than one line runs as it is pasted
    /// unless the program brackets pastes, so that asks first.
    public func paste(_ text: String) throws -> Pasted {
        let hasLineEnd = text.unicodeScalars.contains { $0 == "\n" || $0 == "\r" }
        if try hasLineEnd && !engine.mode(.bracketedPaste) {
            return .needsConfirmation
        }
        return try .bytes(pasteAnyway(text))
    }

    /// Pasted text with every control character that could end a bracketed paste, or act as a
    /// key, replaced by a space.
    public func pasteAnyway(_ text: String) throws -> Data {
        if text.isEmpty { return Data() }
        let bracketed = try engine.mode(.bracketedPaste)
        var text = withoutControls(text).utf8.map { CChar(bitPattern: $0) }
        var bytes = [CChar](repeating: 0, count: text.count + 32)
        var length = 0
        try check(
            ghostty_paste_encode(&text, text.count, bracketed, &bytes, bytes.count, &length))
        return Data(bytes[..<length].map { UInt8(bitPattern: $0) })
    }
}

/// The engine replaces ESC and others but not the C1 controls, and U+009B starts an escape
/// sequence in programs that decode them.
private func withoutControls(_ text: String) -> String {
    let scalars = text.unicodeScalars.map { scalar -> Unicode.Scalar in
        let isControl = scalar.properties.generalCategory == .control
        return isControl && !["\n", "\r", "\t"].contains(scalar) ? " " : scalar
    }
    return String(String.UnicodeScalarView(scalars))
}
