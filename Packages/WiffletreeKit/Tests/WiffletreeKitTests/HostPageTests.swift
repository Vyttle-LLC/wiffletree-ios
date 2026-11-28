import Foundation
import Testing
@testable import WiffletreeKit

struct HostPageTests {
    private let page = HostPage.url(for: "/Users/me/project/mockups/index.html")

    private func resolved(_ reference: String) -> String? {
        URL(string: reference, relativeTo: page).flatMap { HostPage.path(of: $0.absoluteURL) }
    }

    @Test func aPageURLRoundTripsItsPath() {
        let path = "/Users/me/My Project/mockups/index.html"
        #expect(HostPage.url(for: path).absoluteString == "wiffletree-host:///Users/me/My%20Project/mockups/index.html")
        #expect(HostPage.path(of: HostPage.url(for: path)) == path)
    }

    @Test func relativeURLsResolveToHostPaths() {
        #expect(resolved("styles.css") == "/Users/me/project/mockups/styles.css")
        #expect(resolved("./phone.html") == "/Users/me/project/mockups/phone.html")
        #expect(resolved("img/logo.svg?v=2#top") == "/Users/me/project/mockups/img/logo.svg")
        #expect(resolved("../styles.css") == "/Users/me/project/styles.css")
        #expect(resolved("/etc/hosts") == "/etc/hosts")
    }

    @Test func encodedDotSegmentsClimbToo() {
        let url = URL(string: "wiffletree-host:///Users/me/project/mockups/%2e%2e/%2E%2E/secret.txt")!
        #expect(HostPage.path(of: url) == "/Users/me/secret.txt")
        #expect(HostPage.path(of: URL(string: "wiffletree-host:///a/..%2f..%2f..%2fetc")!) == nil)
    }

    @Test func otherURLsNameNoHostPath() {
        #expect(HostPage.path(of: URL(string: "https://example.com/styles.css")!) == nil)
        #expect(HostPage.path(of: URL(string: "wiffletree-host://evil.example/styles.css")!) == nil)
        #expect(HostPage.path(of: URL(string: "wiffletree-host:///../etc/hosts")!) == nil)
        #expect(HostPage.path(of: URL(string: "wiffletree-host:///a/%00.css")!) == nil)
    }

    @Test func theScopeIsTheFolderAboveTheOpenedFiles() {
        let scope = HostPage.Scope(opening: "/Users/me/project/mockups/index.html")
        #expect(scope.root == "/Users/me/project")
        #expect(scope.contains("/Users/me/project/mockups/phone.html"))
        #expect(scope.contains("/Users/me/project/mockups/assets/terminal.js"))
        #expect(scope.contains("/Users/me/project/styles.css"))
        #expect(!scope.contains("/Users/me/secret.txt"))
        #expect(!scope.contains("/Users/me/project-other/styles.css"))
        #expect(!scope.contains("/Users/me/project"))
    }

    @Test func escapesLeaveTheScope() throws {
        let scope = HostPage.Scope(opening: "/repo/design/mockups/index.html")
        let page = HostPage.url(for: "/repo/design/mockups/index.html")
        for escape in ["../../secret.txt", "%2e%2e/%2e%2e/secret.txt", "../../../../../etc/passwd"] {
            let url = try #require(URL(string: escape, relativeTo: page)).absoluteURL
            let path = try #require(HostPage.path(of: url))
            #expect(!scope.contains(path), "\(escape) gave \(path)")
        }
        #expect(scope.contains("/repo/design/styles.css"))
    }

    @Test func filesAreServedWithTheirMIMETypes() {
        #expect(HostPage.mimeType(of: "/a/index.HTML") == "text/html")
        #expect(HostPage.mimeType(of: "/a/styles.css") == "text/css")
        #expect(HostPage.mimeType(of: "/a/mockup.js") == "text/javascript")
        #expect(HostPage.mimeType(of: "/a/logo.svg") == "image/svg+xml")
        #expect(HostPage.mimeType(of: "/a/font.woff2") == "font/woff2")
        #expect(HostPage.mimeType(of: "/a/data.bin") == "application/octet-stream")
        #expect(HostPage.mimeType(of: "/a/Makefile") == "application/octet-stream")
        #expect(HostPage.isPage("/a/index.htm") && !HostPage.isPage("/a/notes.md"))
    }
}

@Suite(.timeLimit(.minutes(1)))
struct HostPageReaderTests {
    private let demo: DemoHostConnection = {
        var options = DemoHostConnection.Options()
        options.sleep = { _ in }
        return DemoHostConnection(options: options)
    }()

    @Test func theDemoServesTheMockupItsStylesAndItsLinkedPage() async throws {
        let reader = HostPageReader(connection: demo, opening: DemoFiles.mockup, maxBytes: Upload.sizeLimit)
        let html = String(decoding: try await reader.contents(of: DemoFiles.mockup), as: UTF8.self)
        #expect(html.contains("<link rel=\"stylesheet\" href=\"station.css\">"))

        let styles = try #require(URL(string: "station.css", relativeTo: HostPage.url(for: DemoFiles.mockup))).absoluteURL
        let stylesPath = try #require(HostPage.path(of: styles))
        #expect(stylesPath == DemoFiles.mockupStyles)
        #expect(String(decoding: try await reader.contents(of: stylesPath), as: UTF8.self).contains("header {"))
        #expect(HostPage.mimeType(of: stylesPath) == "text/css")

        let alerts = String(decoding: try await reader.contents(of: DemoFiles.alertsMockup), as: UTF8.self)
        #expect(alerts.contains("href=\"./station.css\""))
    }

    @Test func itRefusesMissingAndOutOfScopeFiles() async throws {
        let reader = HostPageReader(connection: demo, opening: DemoFiles.mockup, maxBytes: Upload.sizeLimit)
        await #expect(throws: HostPageError.notFound("\(DemoFiles.tidepool)/design/missing.css")) {
            try await reader.contents(of: "\(DemoFiles.tidepool)/design/missing.css")
        }
        await #expect(throws: HostPageError.outOfScope("/Users/demo/.ssh/id_ed25519")) {
            try await reader.contents(of: "/Users/demo/.ssh/id_ed25519")
        }
    }

    @Test func itNeverServesAFileThatRunsWhenOpened() async throws {
        let host = PageHost(files: ["/p/mockups/index.html": Data("<p>".utf8), "/p/mockups/build.command": Data("rm".utf8)])
        let reader = HostPageReader(connection: host, opening: "/p/mockups/index.html", maxBytes: 1024)
        await #expect(throws: HostPageError.runsWhenOpened("/p/mockups/build.command")) {
            try await reader.contents(of: "/p/mockups/build.command")
        }
        #expect(host.reads == [])
    }

    @Test func itReadsEachFileOnceAndNothingOnceClosed() async throws {
        let host = PageHost(files: ["/p/mockups/index.html": Data("<p>".utf8), "/p/styles.css": Data("p {}".utf8)])
        let reader = HostPageReader(connection: host, opening: "/p/mockups/index.html", maxBytes: 1024)
        _ = try await reader.contents(of: "/p/styles.css")
        #expect(try await reader.contents(of: "/p/styles.css") == Data("p {}".utf8))
        #expect(host.reads == ["/p/styles.css"])

        await reader.close()
        await #expect(throws: HostPageError.closed) { try await reader.contents(of: "/p/mockups/index.html") }
    }

    @Test func closingWhileAFileResolvesNeverReadsIt() async throws {
        let (resolving, started) = AsyncStream<Void>.makeStream()
        let (closing, closed) = AsyncStream<Void>.makeStream()
        let host = PageHost(files: ["/p/mockups/index.html": Data("<p>".utf8)]) {
            started.finish()
            // Answers regardless of the caller's cancellation, as a host session does.
            await Task.detached { for await _ in closing {} }.value
        }
        let reader = HostPageReader(connection: host, opening: "/p/mockups/index.html", maxBytes: 1024)
        let load = Task { try await reader.contents(of: "/p/mockups/index.html") }
        for await _ in resolving {}
        await reader.close()
        closed.finish()
        await #expect(throws: CancellationError.self) { try await load.value }
        #expect(host.reads == [])
    }
}

/// A host that serves `files` and counts reads; `.command` files run when opened.
private final class PageHost: HostConnection, @unchecked Sendable {
    private let files: [String: Data]
    private let lock = NSLock()
    private var readPaths: [String] = []

    private let whileResolving: @Sendable () async -> Void

    init(files: [String: Data], whileResolving: @escaping @Sendable () async -> Void = {}) {
        self.files = files
        self.whileResolving = whileResolving
    }

    var reads: [String] { lock.withLock { readPaths } }
    var events: AsyncStream<HostEvent> { AsyncStream { $0.finish() } }
    var states: AsyncStream<ConnectionState> { AsyncStream { $0.finish() } }
    func close() {}

    func request<Command: HostCommand>(_ command: Command) async throws -> Command.Reply {
        switch command {
        case let command as ResolvePathsCommand:
            await whileResolving()
            return command.references.map { path in
                files[path].map { _ in ResolvedPath(path: path, runsWhenOpened: path.hasSuffix(".command")) }
            } as! Command.Reply
        case let command as ReadFileCommand:
            lock.withLock { readPaths.append(command.path) }
            guard let data = files[command.path] else { throw ConnectionError.commandFailed("No such file") }
            return FileContents(path: command.path, data: data.base64EncodedString()) as! Command.Reply
        default:
            throw ConnectionError.commandFailed("Not served")
        }
    }
}
