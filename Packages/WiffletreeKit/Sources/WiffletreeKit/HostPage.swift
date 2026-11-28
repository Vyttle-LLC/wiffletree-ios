import Foundation

/// An HTML file from the host shown as a web page, with the styles, scripts, images and pages it
/// links to. The page loads as `wiffletree-host:///<absolute path>`, so its relative URLs resolve
/// to paths on the host, which `HostPageReader` fetches with `read_file`.
public enum HostPage {
    /// The URL scheme of a page and its files on the host.
    public static let scheme = "wiffletree-host"

    /// Whether the file opens as a web page.
    public static func isPage(_ path: String) -> Bool {
        ["html", "htm"].contains((path as NSString).pathExtension.lowercased())
    }

    /// The URL of the file at `path` on the host.
    public static func url(for path: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = ""
        components.path = path
        return components.url!
    }

    /// The host path a page URL names, with `.` and `..` resolved after percent-decoding, so
    /// `%2e%2e` climbs like `..`. Nil for another scheme, a URL with a host, or a path that is not
    /// absolute or climbs above `/`.
    public static func path(of url: URL) -> String? {
        guard url.scheme?.lowercased() == scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.host?.isEmpty ?? true
        else { return nil }
        return normalized(components.path)
    }

    /// `path` with `.`, `..` and empty segments resolved; nil when it is not absolute, climbs above
    /// `/` or holds a NUL.
    static func normalized(_ path: String) -> String? {
        guard path.hasPrefix("/"), !path.contains("\0") else { return nil }
        var segments: [Substring] = []
        for segment in path.split(separator: "/") {
            switch segment {
            case ".": continue
            case "..": guard segments.popLast() != nil else { return nil }
            default: segments.append(segment)
            }
        }
        return "/" + segments.joined(separator: "/")
    }

    /// The MIME type a file is served with, by its extension.
    public static func mimeType(of path: String) -> String {
        mimeTypes[(path as NSString).pathExtension.lowercased()] ?? "application/octet-stream"
    }

    private static let mimeTypes: [String: String] = [
        "html": "text/html", "htm": "text/html", "css": "text/css",
        "js": "text/javascript", "mjs": "text/javascript", "json": "application/json",
        "txt": "text/plain", "md": "text/markdown", "xml": "application/xml",
        "svg": "image/svg+xml", "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg",
        "gif": "image/gif", "webp": "image/webp", "ico": "image/x-icon", "heic": "image/heic",
        "woff": "font/woff", "woff2": "font/woff2", "ttf": "font/ttf", "otf": "font/otf",
        "mp4": "video/mp4", "pdf": "application/pdf",
    ]

    /// What a page may load from the host: anything under the folder above the folder of the file
    /// opened from the chat. That covers the pages beside it and in folders below it, and files
    /// shared one level up, such as `mockups/index.html` with `mockups/styles.css`,
    /// `mockups/phone.html` and `../styles.css`. The host still refuses paths outside its roots.
    public struct Scope: Equatable, Sendable {
        public let root: String

        public init(opening path: String) {
            let folder = (HostPage.normalized(path) ?? "/") as NSString
            root = (folder.deletingLastPathComponent as NSString).deletingLastPathComponent
        }

        /// Whether the scope holds `path`, which must already be normalized, as
        /// `HostPage.path(of:)` gives it.
        public func contains(_ path: String) -> Bool {
            root == "/" || path.hasPrefix(root + "/")
        }
    }
}

/// Why a page's file was not served.
public enum HostPageError: Error, Equatable, LocalizedError {
    case notOnHost
    case outOfScope(String)
    case notFound(String)
    case runsWhenOpened(String)
    case closed

    public var errorDescription: String? {
        switch self {
        case .notOnHost: "The page asked for something that is not a file on the Mac."
        case .outOfScope(let path): "\((path as NSString).lastPathComponent) is outside the page's folder."
        case .notFound(let path): "\((path as NSString).lastPathComponent) isn't on the Mac."
        case .runsWhenOpened(let path): "\((path as NSString).lastPathComponent) would run when opened."
        case .closed: "The page was closed."
        }
    }
}

/// Reads one viewer's page files from the host: each file in scope once, kept for the viewer's
/// life, so moving between pages does not fetch shared styles again. It refuses files outside the
/// scope and files the host says would run when opened. `close()` cancels the reads in flight.
public actor HostPageReader {
    public nonisolated let scope: HostPage.Scope
    private let connection: any HostConnection
    private let maxBytes: Int
    /// Each file's read, by path: finished ones are the cache. A failed read is dropped, so the
    /// page can ask again.
    private var reads: [String: Task<Data, any Error>] = [:]
    private var isClosed = false

    public init(connection: any HostConnection, opening path: String, maxBytes: Int) {
        self.connection = connection
        self.scope = HostPage.Scope(opening: path)
        self.maxBytes = maxBytes
    }

    /// The bytes of the file at the absolute `path`.
    public func contents(of path: String) async throws -> Data {
        guard !isClosed else { throw HostPageError.closed }
        guard let path = HostPage.normalized(path) else { throw HostPageError.notOnHost }
        guard scope.contains(path) else { throw HostPageError.outOfScope(path) }
        let read = reads[path] ?? Task { [connection, maxBytes] in
            guard let file = try await connection.request(ResolvePathsCommand(references: [path], bases: [])).first ?? nil else {
                throw HostPageError.notFound(path)
            }
            guard !file.runsWhenOpened else { throw HostPageError.runsWhenOpened(path) }
            // A request waits for its reply even when cancelled, so the viewer may have closed.
            try Task.checkCancellation()
            let contents = try await connection.request(ReadFileCommand(path: path, maxBytes: maxBytes))
            try Task.checkCancellation()
            guard let bytes = contents.bytes else { throw ConnectionError.unexpectedMessage("the contents of \(path)") }
            return bytes
        }
        reads[path] = read
        do {
            return try await read.value
        } catch {
            if reads[path] == read { reads[path] = nil }
            throw error
        }
    }

    /// Cancels the reads in flight and refuses later ones.
    public func close() {
        isClosed = true
        reads.values.forEach { $0.cancel() }
        reads = [:]
    }
}
