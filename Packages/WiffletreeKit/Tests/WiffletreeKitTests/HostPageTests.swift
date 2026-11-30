import Foundation
import Synchronization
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

    @Test(arguments: [
        // A file directly in a base stays within it, even with a base above that one.
        ("/w/projects/X/mockup.html", ["/w/projects/X"], "/w/projects/X"),
        ("/w/projects/X/mockup.html", ["/w", "/w/projects/X", "/w/projects"], "/w/projects/X"),
        // A folder below its base reaches one up: the terminal project and this repository.
        ("/w/projects/terminal/mockups/index.html", ["/w/projects/terminal"], "/w/projects/terminal"),
        ("/repo/design/mockups/ticket.html", ["/repo"], "/repo/design"),
        ("/repo/../repo/design/mockups/ticket.html", ["/repo/"], "/repo/design"),
        // No base holds it, not even one whose name it starts with.
        ("/other/mockups/index.html", ["/repo"], "/other/mockups"),
        ("/repo-two/mockups/index.html", ["/repo"], "/repo-two/mockups"),
        ("/Users/x.html", [], "/Users"),
    ])
    func theScopeNeverClimbsAboveTheInnermostBase(path: String, bases: [String], root: String) {
        #expect(HostPage.Scope(opening: path, bases: bases).root == root)
    }

    @Test(arguments: [("mockups/index.html", []), ("/../x.html", []), ("/x.html", []), ("/x.html", ["/"]), ("/a/x.html", ["/"])])
    func theScopeIsNeverTheWholeDisk(path: String, bases: [String]) {
        let scope = HostPage.Scope(opening: path, bases: bases)
        #expect(scope.root != "/")
        for outside in ["/x.html", "/etc/hosts", "/mockups/index.html"] { #expect(!scope.contains(outside)) }
    }

    @Test func theScopeHoldsWhatIsUnderItsFolder() {
        let scope = HostPage.Scope(opening: "/Users/me/project/mockups/index.html", bases: ["/Users/me/project"])
        #expect(scope.root == "/Users/me/project")
        #expect(scope.contains("/Users/me/project/mockups/phone.html"))
        #expect(scope.contains("/Users/me/project/mockups/assets/terminal.js"))
        #expect(scope.contains("/Users/me/project/styles.css"))
        #expect(!scope.contains("/Users/me/secret.txt"))
        #expect(!scope.contains("/Users/me/project-other/styles.css"))
        #expect(!scope.contains("/Users/me/project"))
    }

    @Test func escapesLeaveTheScope() throws {
        let scope = HostPage.Scope(opening: "/repo/design/mockups/index.html", bases: ["/repo"])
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

    private func reader(
        of path: String = "/p/mockups/index.html", base: String = "/p",
        connection: @escaping @Sendable () async throws -> any HostConnection
    ) -> HostPageReader {
        HostPageReader(scope: HostPage.Scope(opening: path, bases: [base]), maxBytes: Upload.sizeLimit, connection: connection)
    }

    @Test func aSymlinkOutOfTheScopeIsRefusedAndOneWithinItIsServed() async throws {
        let host = PageHost(
            files: ["/p/mockups/secret.css": Data("no".utf8), "/p/mockups/styles.css": Data("yes".utf8)],
            links: ["/p/mockups/secret.css": "/other/secret.css", "/p/mockups/styles.css": "/p/shared/styles.css"]
        )
        let reader = reader { host }
        await #expect(throws: HostPageError.outOfScope("/p/mockups/secret.css")) {
            try await reader.contents(of: "/p/mockups/secret.css")
        }
        #expect(try await reader.contents(of: "/p/mockups/styles.css") == Data("yes".utf8))
    }

    @Test func aProjectReachedThroughASymlinkStillOpens() async throws {
        let host = PageHost(
            files: ["/p/mockups/index.html": Data("<p>".utf8)],
            links: ["/p": "/private/p", "/p/mockups/index.html": "/private/p/mockups/index.html"]
        )
        #expect(try await reader { host }.contents(of: "/p/mockups/index.html") == Data("<p>".utf8))
    }

    @Test func eachReadUsesTheCurrentConnection() async throws {
        let old = PageHost(files: ["/p/mockups/index.html": Data("<p>".utf8)])
        let new = PageHost(files: ["/p/styles.css": Data("p {}".utf8)])
        let current = Mutex<PageHost>(old)
        let reader = reader { current.withLock { $0 } }
        _ = try await reader.contents(of: "/p/mockups/index.html")
        current.withLock { $0 = new }
        #expect(try await reader.contents(of: "/p/styles.css") == Data("p {}".utf8))
        #expect(old.reads == ["/p/mockups/index.html"])
    }

    @Test func theDemoServesTheMockupItsStylesAndItsLinkedPage() async throws {
        let reader = reader(of: DemoFiles.mockup, base: DemoFiles.tidepool) { [demo] in demo }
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
        let reader = reader(of: DemoFiles.mockup, base: DemoFiles.tidepool) { [demo] in demo }
        await #expect(throws: HostPageError.notFound("\(DemoFiles.tidepool)/design/missing.css")) {
            try await reader.contents(of: "\(DemoFiles.tidepool)/design/missing.css")
        }
        await #expect(throws: HostPageError.outOfScope("/Users/demo/.ssh/id_ed25519")) {
            try await reader.contents(of: "/Users/demo/.ssh/id_ed25519")
        }
    }

    @Test func itNeverServesAFileThatRunsWhenOpened() async throws {
        let host = PageHost(files: ["/p/mockups/index.html": Data("<p>".utf8), "/p/mockups/build.command": Data("rm".utf8)])
        let reader = reader { host }
        await #expect(throws: HostPageError.runsWhenOpened("/p/mockups/build.command")) {
            try await reader.contents(of: "/p/mockups/build.command")
        }
        #expect(host.reads == [])
    }

    @Test func itReadsEachFileOnceAndNothingOnceClosed() async throws {
        let host = PageHost(files: ["/p/mockups/index.html": Data("<p>".utf8), "/p/styles.css": Data("p {}".utf8)])
        let reader = reader { host }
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
        let reader = reader { host }
        let load = Task { try await reader.contents(of: "/p/mockups/index.html") }
        for await _ in resolving {}
        await reader.close()
        closed.finish()
        await #expect(throws: CancellationError.self) { try await load.value }
        #expect(host.reads == [])
    }

    /// A page asks for all its files at once; the host lets only so many of a device's wait.
    @Test func aPageWithManyFilesLosesNone() async throws {
        let host = BusyHost()
        let reader = reader { host }
        let read = await withTaskGroup(of: Bool.self) { group in
            for image in 0..<200 {
                group.addTask { (try? await reader.contents(of: "/p/mockups/\(image).png")) != nil }
            }
            return await group.reduce(into: 0) { $0 += $1 ? 1 : 0 }
        }
        #expect(read == 200)
        #expect(await host.refused == 0)
        #expect(await host.mostWaiting < BusyHost.maxWaiting)
    }

    @Test func aFileThatFailsFreesItsPlace() async throws {
        let host = PageHost(files: ["/p/mockups/index.html": Data("<p>".utf8)])
        let reader = reader { host }
        for missing in 0..<20 {
            await #expect(throws: HostPageError.notFound("/p/mockups/\(missing).png")) {
                try await reader.contents(of: "/p/mockups/\(missing).png")
            }
        }
        #expect(try await reader.contents(of: "/p/mockups/index.html") == Data("<p>".utf8))
    }

    @Test func closingEndsTheReadsThatWaitToBeSentAndSendsNone() async throws {
        let (answering, answered) = AsyncStream<Void>.makeStream()
        let sent = Counter(), ended = Counter()
        let host = PageHost(files: [:]) { [sent, answering] in
            sent.add()
            await Task.detached { for await _ in answering {} }.value
        }
        let reader = reader { host }
        let loads = (0..<10).map { image in
            Task { [reader, ended] in
                _ = try? await reader.contents(of: "/p/mockups/\(image).png")
                ended.add()
            }
        }
        func eventually(_ condition: () -> Bool) async throws {
            for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        }
        try await eventually { sent.count == 4 }
        // Long enough for all ten to have asked.
        try await Task.sleep(for: .milliseconds(200))
        await reader.close()
        // The host has answered nothing, so only those waiting to be sent can have ended.
        try await eventually { ended.count == 6 }
        #expect(ended.count == 6)
        answered.finish()
        for load in loads { await load.value }
        #expect(sent.count == 4)
    }
}

/// A count several tasks add to. A class, so that each can capture it by value: a `Mutex` cannot be
/// copied into a capture list.
private final class Counter: Sendable {
    private let value = Mutex(0)

    var count: Int { value.withLock { $0 } }
    func add() { value.withLock { $0 += 1 } }
}

/// A host that answers file requests as the real one does: one at a time, refusing more once
/// `maxWaiting` wait for their turn.
private actor BusyHost: HostConnection {
    static let maxWaiting = 32
    private var isAnswering = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private(set) var mostWaiting = 0
    private(set) var refused = 0

    nonisolated var events: AsyncStream<HostEvent> { AsyncStream { $0.finish() } }
    nonisolated var states: AsyncStream<ConnectionState> { AsyncStream { $0.finish() } }
    nonisolated func close() {}

    func request<Command: HostCommand>(_ command: Command) async throws -> Command.Reply {
        if isAnswering {
            guard waiting.count < Self.maxWaiting else {
                refused += 1
                throw ConnectionError.commandFailed("Many file requests from this device are waiting. Ask again in a moment.")
            }
            mostWaiting = max(mostWaiting, waiting.count + 1)
            await withCheckedContinuation { waiting.append($0) }
        }
        isAnswering = true
        try await Task.sleep(for: .milliseconds(1))
        if waiting.isEmpty { isAnswering = false } else { waiting.removeFirst().resume() }
        return switch command {
        case let command as ResolvePathsCommand: command.references.map { ResolvedPath(path: $0, runsWhenOpened: false) } as! Command.Reply
        case let command as ReadFileCommand: FileContents(path: command.path, data: "") as! Command.Reply
        case let command as ListFolderCommand: FolderListing(path: command.path) as! Command.Reply
        default: throw ConnectionError.commandFailed("Not served")
        }
    }
}

/// A host that serves `files` and counts reads; `.command` files run when opened.
private final class PageHost: HostConnection, @unchecked Sendable {
    private let files: [String: Data]
    private let lock = NSLock()
    private var readPaths: [String] = []

    private let whileResolving: @Sendable () async -> Void

    private let links: [String: String]

    /// - Parameter links: Where paths lead once symlinks are resolved; others lead to themselves.
    init(files: [String: Data], links: [String: String] = [:], whileResolving: @escaping @Sendable () async -> Void = {}) {
        self.files = files
        self.links = links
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
            return FileContents(path: links[command.path] ?? command.path, data: data.base64EncodedString()) as! Command.Reply
        case let command as ListFolderCommand:
            return FolderListing(path: links[command.path] ?? command.path) as! Command.Reply
        default:
            throw ConnectionError.commandFailed("Not served")
        }
    }
}
