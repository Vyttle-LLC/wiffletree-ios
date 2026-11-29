/// A name someone else chose, as a screen shows it: it must not change what is around it. The
/// rules are the Mac's (`crates/workspace-desktop/src/device_name.rs` in Vyttle-LLC/wiffletree).
public enum PlainName {
    private static let longest = 40
    /// Marks in a row on one letter: more would draw far over other lines.
    private static let mostMarks = 4

    /// `name` as one short line of visible text, in its own direction.
    public static func of(_ name: String) -> String {
        var plain = String.UnicodeScalarView()
        var marks = 0
        for scalar in name.unicodeScalars {
            let scalar: Unicode.Scalar = scalar.properties.isWhitespace ? " " : scalar
            if isHidden(scalar) || (scalar == " " && (plain.isEmpty || plain.last == " ")) { continue }
            marks = isMark(scalar) ? marks + 1 : 0
            if marks > mostMarks || (marks > 0 && plain.isEmpty) { continue }
            if plain.count == longest {
                if plain.last == " " { plain.removeLast() }
                plain.append("…")
                break
            }
            plain.append(scalar)
        }
        if plain.last == " " { plain.removeLast() }
        if plain.isEmpty { return "A device with no name" }
        // Isolated, so it does not reorder the sentence it is put in.
        return plain.contains(where: isRightToLeft) ? "\u{2068}\(String(plain))\u{2069}" : String(plain)
    }

    /// "Michael's iPhone (e4519b07)": two devices may have one name. Nothing is decided by either.
    public static func of(_ name: String, shortID: String) -> String {
        let id = shortID.unicodeScalars.filter { $0.isASCII && $0.properties.isASCIIHexDigit }.prefix(8)
        return id.isEmpty ? of(name) : "\(of(name)) (\(String(String.UnicodeScalarView(id))))"
    }

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .spacingMark: true
        default: false
        }
    }

    /// Controls, direction marks, and what draws as nothing or as blank space.
    private static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.generalCategory == .control { return true }
        return switch scalar {
        case "\u{ad}", "\u{34f}", "\u{61c}", "\u{115f}", "\u{1160}", "\u{17b4}", "\u{17b5}",
            "\u{180b}"..."\u{180f}", "\u{200b}"..."\u{200f}", "\u{2028}"..."\u{202e}",
            "\u{2060}"..."\u{206f}", "\u{2800}", "\u{3164}", "\u{fe00}"..."\u{fe0f}",
            "\u{feff}", "\u{ffa0}", "\u{fff0}"..."\u{fffd}", "\u{e000}"..."\u{f8ff}",
            "\u{1bca0}"..."\u{1bca3}", "\u{1d173}"..."\u{1d17a}", "\u{e0000}"..."\u{10ffff}":
            true
        default: false
        }
    }

    private static func isRightToLeft(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "\u{590}"..."\u{8ff}", "\u{fb1d}"..."\u{fdff}", "\u{fe70}"..."\u{fefc}",
            "\u{10800}"..."\u{10fff}", "\u{1e800}"..."\u{1efff}":
            true
        default: false
        }
    }
}
