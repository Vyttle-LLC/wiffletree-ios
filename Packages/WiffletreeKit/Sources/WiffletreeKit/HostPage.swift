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
    /// opened from the chat, but never above the innermost link base (a project home, a ticket
    /// worktree, an agent's directory) that holds the file. With no such base, only the file's own
    /// folder. That covers `design/mockups/*.html` with `../styles.css` and a project's
    /// `mockups/`, while a page directly in a project's home stays within that project. The scope
    /// is never `/`: a path that gives no folder, or `/`, gives a scope that holds nothing.
    public struct Scope: Equatable, Sendable {
        public let root: String?

        public init(opening path: String, bases: [String]) {
            guard let path = HostPage.normalized(path) else {
                self.init(root: nil)
                return
            }
            let folder = (path as NSString).deletingLastPathComponent
            let base = bases.compactMap(HostPage.normalized)
                .filter { Scope(root: $0).contains(path) }
                .max { $0.utf8.count < $1.utf8.count }
            let widens = base != nil && base != folder
            self.init(root: widens ? (folder as NSString).deletingLastPathComponent : folder)
        }

        init(root: String?) {
            self.root = root == "/" ? nil : root
        }

        /// Whether the scope holds `path`, which must already be normalized, as
        /// `HostPage.path(of:)` gives it.
        public func contains(_ path: String) -> Bool {
            root.map { path.hasPrefix($0 + "/") } ?? false
        }
    }
}

/// Why a page's file was not served.
public enum HostPageError: Error, Equatable, LocalizedError {
    case notOnHost
    case outOfScope(String)
    case notFound(String)
    case runsWhenOpened(String)
    case notShowable(String)
    case closed

    public var errorDescription: String? {
        switch self {
        case .notOnHost: "The page asked for something that is not a file on the Mac."
        case .outOfScope(let path): "\((path as NSString).lastPathComponent) is outside the page's folder."
        case .notFound(let path): "\((path as NSString).lastPathComponent) isn't on the Mac."
        case .runsWhenOpened(let path): "\((path as NSString).lastPathComponent) would run when opened."
        case .notShowable(let path): "\((path as NSString).lastPathComponent) can't be shown in a page."
        case .closed: "The page was closed."
        }
    }
}

/// Reads one viewer's page files from the host: each file in scope once, kept for the viewer's
/// life, so moving between pages does not fetch shared styles again. It refuses files outside the
/// scope, symlinks to files outside it, and files the host says would run when opened. Each
/// request goes to the host's current connection, so a page still works after a reconnect.
/// `close()` cancels the reads in flight.
public actor HostPageReader {
    public nonisolated let scope: HostPage.Scope
    private let connection: @Sendable () async throws -> any HostConnection
    private let maxBytes: Int
    /// The scope with its folder's symlinks resolved, once the host has said where that is.
    private var canonicalScope: HostPage.Scope?
    /// Each file's read, by path: finished ones are the cache. A failed read is dropped, so the
    /// page can ask again.
    private var reads: [String: Task<Data, any Error>] = [:]
    private var isClosed = false
    /// How many more requests may be sent now. The host answers a device's file requests one at a
    /// time and refuses them once many wait, and a page asks for all its files together.
    private var freeSlots = 4
    private var waitingForSlot: [CheckedContinuation<Void, Never>] = []

    /// - Parameter connection: The host's connection now, asked for with each request.
    public init(
        scope: HostPage.Scope, maxBytes: Int, connection: @escaping @Sendable () async throws -> any HostConnection
    ) {
        self.scope = scope
        self.maxBytes = maxBytes
        self.connection = connection
    }

    /// The bytes of the file at the absolute `path`.
    public func contents(of path: String) async throws -> Data {
        guard !isClosed else { throw HostPageError.closed }
        guard let path = HostPage.normalized(path) else { throw HostPageError.notOnHost }
        guard let root = scope.root, scope.contains(path) else { throw HostPageError.outOfScope(path) }
        let read = reads[path] ?? Task {
            guard let file = try await request(ResolvePathsCommand(references: [path], bases: [])).first ?? nil else {
                throw HostPageError.notFound(path)
            }
            guard !file.runsWhenOpened else { throw HostPageError.runsWhenOpened(path) }
            let canonicalScope = try await resolvedScope(at: root)
            let contents = try await request(ReadFileCommand(path: path, maxBytes: maxBytes))
            // `resolve_paths` answers the path as written; only `read_file` says where it led.
            guard canonicalScope.contains(contents.path) else { throw HostPageError.outOfScope(path) }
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

    /// The scope as the host resolves it, so a project reached through a symlink still opens.
    private func resolvedScope(at root: String) async throws -> HostPage.Scope {
        if let canonicalScope { return canonicalScope }
        let resolved = HostPage.Scope(root: try await request(ListFolderCommand(path: root)).path)
        canonicalScope = resolved
        return resolved
    }

    /// Nothing is sent once cancelled. A request already sent waits for its reply even so, so a
    /// reply may come after the viewer closed.
    private func request<Command: HostCommand>(_ command: Command) async throws -> Command.Reply {
        await takeSlot()
        defer { giveSlotBack() }
        let connection = try await connection()
        try Task.checkCancellation()
        let reply = try await connection.request(command)
        try Task.checkCancellation()
        return reply
    }

    private func takeSlot() async {
        if freeSlots > 0 {
            freeSlots -= 1
        } else {
            await withCheckedContinuation { waitingForSlot.append($0) }
        }
    }

    private func giveSlotBack() {
        if waitingForSlot.isEmpty {
            freeSlots += 1
        } else {
            waitingForSlot.removeFirst().resume()
        }
    }

    /// Cancels the reads in flight and refuses later ones.
    public func close() {
        isClosed = true
        reads.values.forEach { $0.cancel() }
        reads = [:]
        // Cancelled, they send nothing, so they need not wait for a reply to free their slot.
        waitingForSlot.forEach { $0.resume() }
        waitingForSlot = []
    }
}
