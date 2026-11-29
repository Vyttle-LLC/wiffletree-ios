/// Making strings a program chose safe to show or open. The rules are the Mac's
/// (`crates/ghostty-vt/src/untrusted.rs`).
enum Untrusted {
    static let longestLink = 2048
    private static let longestTitle = 200

    /// A title without characters that hide, reorder or break text.
    static func title(_ text: String) -> String {
        var scalars = text.unicodeScalars.filter { !isDeceptive($0) }.prefix(longestTitle)
        while scalars.first?.properties.isWhitespace == true { scalars.removeFirst() }
        while scalars.last?.properties.isWhitespace == true { scalars.removeLast() }
        return String(String.UnicodeScalarView(scalars))
    }

    /// The link, when it is `http` or `https` with a host, names no user, which would make
    /// `https://bank.example@evil.example` look like the bank, and has no character that could
    /// deceive. Links found in plain output go through this too.
    static func webLink(_ link: String) -> String? {
        let scalars = link.unicodeScalars
        guard link.utf8.count <= longestLink,
            let rest = afterScheme(scalars[...])
        else { return nil }
        let authority = rest.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        let host = authority.prefix { $0 != ":" }
        // Some readers take a backslash for a slash, so they disagree on where the host ends.
        let isUnsafe = scalars.contains {
            $0 == "\\" || $0.properties.isWhitespace || isDeceptive($0)
        }
        return host.isEmpty || authority.contains("@") || isUnsafe ? nil : link
    }

    /// What follows `http://` or `https://`, or nil for anything else.
    static func afterScheme<Scalars: Collection<Unicode.Scalar>>(
        _ scalars: Scalars
    ) -> Scalars.SubSequence? {
        for scheme in ["https://", "http://"] {
            let start = scalars.prefix(scheme.count)
            let matches = start.elementsEqual(scheme.unicodeScalars) {
                $0.properties.lowercaseMapping == String($1)
            }
            if matches {
                return scalars.dropFirst(scheme.count)
            }
        }
        return nil
    }

    /// Control characters, and the format characters that reorder or hide the text around them.
    private static func isDeceptive(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.generalCategory == .control { return true }
        return switch scalar {
        case "\u{ad}", "\u{34f}", "\u{61c}", "\u{115f}", "\u{1160}", "\u{180e}",
            "\u{200b}"..."\u{200f}", "\u{2028}"..."\u{202e}", "\u{2060}"..."\u{206f}",
            "\u{3164}", "\u{feff}", "\u{ffa0}", "\u{fff9}"..."\u{fffb}",
            "\u{e0000}"..."\u{e007f}":
            true
        default: false
        }
    }
}
