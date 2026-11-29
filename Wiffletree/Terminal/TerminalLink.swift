import Foundation

/// A link a program printed, to show whole before it is opened: `http` or `https` only, with a
/// host and no user, which would make `https://bank.example@evil.example` look like the bank.
struct TerminalLink: Equatable {
    /// What is opened, and what is shown: the URL itself, its host as the network will look it up.
    let url: URL

    var destination: String { url.absoluteString }

    var host: String { url.host(percentEncoded: true) ?? "" }

    init?(_ text: String) {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host(percentEncoded: true), !host.isEmpty, host.count <= Self.longestHost,
              host.split(separator: ".").allSatisfy({ $0.count <= Self.longestLabel }),
              host.unicodeScalars.allSatisfy({ $0.isASCII && $0 > " " }), url.user == nil, url.password == nil
        else { return nil }
        self.url = url
    }

    /// The most a name that can be looked up has.
    private static let longestHost = 253
    private static let longestLabel = 63

    /// The host in so many lines of so many characters. One that does not fit loses its beginning:
    /// who owns a name is said at its end.
    func host(columns: Int, lines: Int) -> String {
        let room = max(columns * lines, 2)
        return host.count <= room ? host : "…" + host.suffix(room - 1)
    }

    /// The same URL for Safari alone, so that neither another browser nor an app that claims the
    /// site is given it.
    var inSafari: URL? { URL(string: "x-safari-\(destination)") }
}
