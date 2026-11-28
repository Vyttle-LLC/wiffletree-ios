import Foundation
import SwiftUI
import Synchronization
import Testing
import WebKit
import WiffletreeKit
@testable import Wiffletree

struct PageNavigationTests {
    private let page = URL(string: "wiffletree-host:///p/mockups/phone.html")!
    private let web = URL(string: "https://example.com/?secret")!

    @Test func aHostPageLoadsAndOneForANewWindowLoadsInPlace() {
        for isLink in [true, false] {
            #expect(PageNavigation(to: page, isLink: isLink, opensNewWindow: false) == .allow)
            #expect(PageNavigation(to: page, isLink: isLink, opensNewWindow: true) == .openInPlace(page))
        }
    }

    @Test func aWebLinkIsAskedAbout() {
        for url in [web, URL(string: "HTTP://example.com")!] {
            for opensNewWindow in [true, false] {
                #expect(PageNavigation(to: url, isLink: true, opensNewWindow: opensNewWindow) == .ask(url))
                #expect(PageNavigation(to: url, isLink: false, opensNewWindow: opensNewWindow) == .cancel)
            }
        }
    }

    @Test(arguments: ["file:///etc/hosts", "about:srcdoc", "data:text/html,x", "javascript:1", "tel:1", "wiffletree-file:///p/x.html"])
    func anythingElseIsCancelled(url: String) {
        #expect(PageNavigation(to: URL(string: url), isLink: true, opensNewWindow: false) == .cancel)
        #expect(PageNavigation(to: nil, isLink: true, opensNewWindow: false) == .cancel)
    }
}

/// A host with a home project at `/p`, serving `files`.
private final class PageHost: HostConnection {
    let events = AsyncStream<HostEvent> { _ in }
    let states: AsyncStream<ConnectionState>
    private let files: [String: String]
    private let isClosed = Mutex(false)

    init(files: [String: String], capabilities: Set<String> = ["files", "folders"]) {
        self.files = files
        states = AsyncStream {
            $0.yield(.connected(address: HostAddress(host: "studio.local"), level: .control, capabilities: capabilities))
        }
    }

    func close() { isClosed.withLock { $0 = true } }

    func request<Command: HostCommand>(_ command: Command) async throws -> Command.Reply {
        if isClosed.withLock({ $0 }) { throw ConnectionError.closed }
        let reply: Any? = switch command {
        case is SnapshotCommand:
            try JSONDecoder().decode(Snapshot.self, from: Data("""
                {"projects": [{"id": "p", "name": "P", "home": "/p"}], "attention": [],
                 "sessions": [{"id": "s", "projectId": "p", "name": "P", "role": "project_orchestrator", "provider": "claude", "status": "ready"}]}
                """.utf8))
        case let command as ResolvePathsCommand:
            command.references.map { path in files[path].map { _ in ResolvedPath(path: path, runsWhenOpened: false) } }
        case let command as ReadFileCommand:
            files[command.path].map { FileContents(path: command.path, data: Data($0.utf8).base64EncodedString()) }
        case let command as ListFolderCommand:
            FolderListing(path: command.path)
        default:
            nil
        }
        guard let reply else { throw ConnectionError.commandFailed("Not served") }
        return reply as! Command.Reply
    }
}

/// A page with some of `PageBrowser`'s settings changed, to see what one of them does alone. It
/// follows no links, as the app's does not.
@MainActor
private struct LoopbackPage {
    @MainActor
    final class Decided {
        var links = 0
    }

    private struct FollowsNoLinks: WebPage.NavigationDeciding {
        let decided: Decided

        func decidePolicy(
            for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences
        ) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated else { return .allow }
            decided.links += 1
            return .cancel
        }
    }

    let decided = Decided()
    private let page: WebPage
    private let base: URL

    init(_ configuration: WebPage.Configuration, at base: String) {
        page = WebPage(configuration: configuration, navigationDecider: FollowsNoLinks(decided: decided))
        self.base = URL(string: base)!
    }

    func run(_ script: String) async throws -> Any? {
        for try await _ in page.load(html: "<body>", baseURL: base) {}
        return try await page.callJavaScript(script)
    }
}

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct PageBrowserTests {
    private let index = "/p/mockups/index.html"
    /// Says it runs, then tries WebTransport to the port it is sent.
    private static let transportWorker = """
        onmessage = event => { postMessage('runs'); new WebTransport('https://127.0.0.1:' + event.data + '/?secret').ready.catch(() => {}) }
        """
    private let files = [
        "/p/mockups/index.html": """
            <link rel="stylesheet" href="styles.css"><script src="mockup.js"></script>
            <a id="next" href="phone.html">n</a><a id="blank" target="_blank" href="phone.html">b</a>
            <a id="missing" href="gone.html">m</a>
            <a id="pdf" href="design.pdf">p</a><a id="zip" href="design.zip">z</a><a id="heic" href="design.heic">h</a>
            <a id="web" href="https://example.com/?one">w</a><a id="other" href="https://example.org/?two">o</a>
            """,
        "/p/mockups/styles.css": "body { color: rgb(1, 2, 3) }",
        "/p/mockups/mockup.js": "window.ran = 'yes'",
        "/p/mockups/phone.html": "<p>Phone</p>",
        "/p/mockups/worker.js": transportWorker,
        "/p/mockups/design.pdf": "%PDF-1.4",
        "/p/mockups/design.zip": "PK",
        "/p/mockups/design.heic": "heic",
        "/p/mockup.html": "<p>Top</p>",
        "/q/secret.txt": "secret",
    ]

    /// Waits long enough for a simulator that is slow to start a page's process.
    private func eventually(sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async throws {
        for _ in 0..<2000 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition(), sourceLocation: sourceLocation)
    }

    private func chat(_ connect: @escaping () -> PageHost) async throws -> (LiveHost, ProjectChat) {
        let host = LiveHost(id: .demo, paired: nil, lastSeen: nil, connect: connect)
        try await eventually { host.isConnected && host.snapshot != nil }
        return (host, ProjectChat(host: host, projectID: "p"))
    }

    private func opened() async throws -> (PageBrowser, WebPage) {
        let (_, chat) = try await chat { PageHost(files: files) }
        let browser = PageBrowser(reader: chat.pageReader(opening: index))
        try await browser.open(index)
        let page = try #require(browser.page)
        try await eventually { page.url == HostPage.url(for: index) && !page.isLoading }
        return (browser, page)
    }

    private func click(_ id: String, on page: WebPage) async throws {
        _ = try await page.callJavaScript("document.getElementById('\(id)').click()")
    }

    @Test func thePagesStylesAndScriptsLoad() async throws {
        let (_, page) = try await opened()
        #expect(try await page.callJavaScript("return getComputedStyle(document.body).color") as? String == "rgb(1, 2, 3)")
        #expect(try await page.callJavaScript("return window.ran") as? String == "yes")
    }

    @Test func aScriptedWebLinkOnlyAsksAndFurtherOnesAreDropped() async throws {
        let (browser, page) = try await opened()
        try await click("web", on: page)
        try await eventually { browser.webLink != nil }
        try await click("other", on: page)
        try await Task.sleep(for: .milliseconds(300))
        #expect(browser.webLink?.absoluteString == "https://example.com/?one")
        #expect(page.url == HostPage.url(for: index))

        browser.webLink = nil
        try await click("other", on: page)
        try await eventually { browser.webLink?.host() == "example.org" }
    }

    @Test func aScriptCannotNavigateToTheWeb() async throws {
        let (browser, page) = try await opened()
        _ = try await page.callJavaScript("location.href = 'https://example.com/?leak'")
        try await Task.sleep(for: .milliseconds(300))
        #expect(browser.webLink == nil)
        #expect(page.url == HostPage.url(for: index))
    }

    @Test func thePagesOwnWebLoadsAreBlocked() async throws {
        let server = try await LoopbackServer()
        let (_, page) = try await opened()
        let load = "return await new Promise(done => { const i = new Image(); i.onload = () => done('loaded'); i.onerror = () => done('failed'); i.src = '\(server.url)/pixel.png' })"
        #expect(try await page.callJavaScript(load) as? String == "failed")
        #expect(server.connections == 0)

        // The same load without the blocker does arrive, so the check above can fail.
        let open = WebPage()
        for try await _ in open.load(html: "<p>", baseURL: URL(string: "http://127.0.0.1")!) {}
        _ = try await open.callJavaScript(load)
        #expect(server.connections > 0)

        // The rules alone block it too.
        var configuration = try await PageBrowser.keptFromTheWeb()
        configuration.loadsSubresources = true
        let ruled = LoopbackPage(configuration, at: "http://127.0.0.1")
        let before = server.connections
        #expect(try await ruled.run(load) as? String == "failed")
        #expect(server.connections == before)
    }

    /// Scripts that try to reach `port` on this device by what content rules do not cover, each
    /// setting `window.reached` just before it does. A new frame and a worker get their own copies
    /// of what a page could have lost. The worker's file is `worker`.
    private func otherRoutes(to port: UInt16, worker: String) -> [String: String] {
        let turn = """
            window.reached = true;
            const p = new realm.RTCPeerConnection({iceServers: [{urls: 'turn:127.0.0.1:\(port)?transport=tcp', username: 'secret', credential: 'b'}]});
            p.createDataChannel('x');
            await p.setLocalDescription(await p.createOffer());
            """
        let transport = """
            window.reached = true;
            new realm.WebTransport('https://127.0.0.1:\(port)/?secret').ready.catch(() => {});
            """
        let frame = """
            const f = document.createElement('iframe'); document.body.append(f); const realm = f.contentWindow;
            if (typeof realm.Array != 'function') throw 'no realm';
            """
        return [
            "WebRTC": "const realm = window; \(turn)", "WebTransport": "const realm = window; \(transport)",
            "WebRTC in a frame": frame + turn, "WebTransport in a frame": frame + transport,
            "WebTransport in a worker": """
                const w = new Worker(\(worker));
                await new Promise((runs, fails) => { w.onmessage = runs; w.onerror = fails; w.postMessage(\(port)) });
                window.reached = true;
                """,
            "Preconnect": """
                const l = document.createElement('link'); l.rel = 'preconnect'; l.href = 'http://127.0.0.1:\(port)';
                document.head.append(l); window.reached = l.isConnected;
                """,
        ]
    }

    @Test(arguments: ["WebRTC", "WebTransport", "WebRTC in a frame", "WebTransport in a frame", "WebTransport in a worker", "Preconnect"])
    func aScriptHasNoOtherRouteToTheWeb(route: String) async throws {
        let server = try await LoopbackServer()
        let script = try #require(otherRoutes(to: server.port, worker: "'worker.js'")[route])
        let (browser, page) = try await opened()
        // What the page lacks throws.
        _ = try? await page.callJavaScript(script)
        try await Task.sleep(for: .seconds(2))
        #expect(try await page.callJavaScript("return window.reached") as? Bool == true)
        #expect(server.connections == 0)
        #expect(browser.page != nil)

        // The same script without the page's restrictions does arrive, so the check above can fail.
        let blob = "URL.createObjectURL(new Blob([`\(Self.transportWorker)`], {type: 'text/javascript'}))"
        let unrestricted = try #require(otherRoutes(to: server.port, worker: blob)[route])
        let open = WebPage()
        for try await _ in open.load(html: "<body>", baseURL: URL(string: route == "Preconnect" ? "http://localhost" : "https://localhost")!) {}
        _ = try await open.callJavaScript(unrestricted)
        try await eventually { server.connections > 0 }
    }

    private func link(to url: String, attribute: String) -> String {
        """
        const a = document.createElement('a'); a.href = '\(url)'; \
        if ('\(attribute)') a.setAttribute('\(attribute)', ''); document.body.append(a); a.click();
        """
    }

    /// WebKit connects to a link before it asks whether to follow it, so asking is not enough. A
    /// loopback address goes around the proxy; a `.localhost` name resolves to this device, yet
    /// goes to the proxy as any other name does.
    @Test(arguments: ["127.0.0.1", "secret.localhost"], ["", "download"])
    func aScriptedWebLinkConnectsNowhere(host: String, attribute: String) async throws {
        let server = try await LoopbackServer()
        let script = link(to: "https://\(host):\(server.port)/", attribute: attribute)
        let (browser, page) = try await opened()
        _ = try await page.callJavaScript(script)
        try await eventually { browser.webLink != nil }
        try await Task.sleep(for: .seconds(2))
        #expect(server.connections == 0)

        let open = WebPage()
        for try await _ in open.load(html: "<body>", baseURL: URL(string: "http://localhost")!) {}
        _ = try? await open.callJavaScript(script)
        try await eventually { server.connections > 0 }
    }

    /// The early connection is blocked twice. This is the proxy alone.
    @Test(arguments: ["", "download"])
    func theProxyAloneKeepsALinkFromANamedHost(attribute: String) async throws {
        let server = try await LoopbackServer()
        var configuration = try await PageBrowser.keptFromTheWeb()
        configuration.loadsSubresources = true
        let page = LoopbackPage(configuration, at: "https://localhost")
        _ = try await page.run(link(to: "https://secret.localhost:\(server.port)/", attribute: attribute))
        try await eventually { page.decided.links > 0 }
        try await Task.sleep(for: .seconds(2))
        #expect(server.connections == 0)

        configuration.websiteDataStore = .nonPersistent()
        let unproxied = LoopbackPage(configuration, at: "https://localhost")
        _ = try await unproxied.run(link(to: "https://secret.localhost:\(server.port)/", attribute: attribute))
        try await eventually { server.connections > 0 }
    }

    @Test(arguments: ["pdf", "heic", "zip"])
    func aLinkToWhatAPageCannotShowSaysSo(type: String) async throws {
        let (browser, page) = try await opened()
        try await click(type, on: page)
        try await eventually { browser.problem != nil }
        #expect(browser.problem as? HostPageError == .notShowable("/p/mockups/design.\(type)"))
        try await eventually { !page.isLoading }
        #expect(page.url == HostPage.url(for: index))
        #expect(try await page.callJavaScript("return window.ran") as? String == "yes")
    }

    /// Only a person's long press shows the leak, so this checks that its preview is off.
    @Test func aLongPressPreviewsNoLink() async throws {
        let (host, chat) = try await chat { PageHost(files: files) }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: PageViewer(chat: chat, file: OpenedFile(path: index)).environment(host)
        )
        window.isHidden = false
        defer { window.isHidden = true }
        func webView(in view: UIView) -> WKWebView? {
            view as? WKWebView ?? view.subviews.lazy.compactMap(webView(in:)).first
        }
        try await eventually { webView(in: window) != nil }
        try await eventually { webView(in: window)?.url != nil }
        #expect(webView(in: window)?.allowsLinkPreview == false)
    }

    @Test func aMissingPageSaysSoAndKeepsTheCurrentOne() async throws {
        let (browser, page) = try await opened()
        try await click("missing", on: page)
        try await eventually { browser.problem != nil }
        #expect(browser.problem as? HostPageError == .notFound("/p/mockups/gone.html"))
        try await eventually { !page.isLoading }
        #expect(page.url == HostPage.url(for: index))
        #expect(try await page.callJavaScript("return window.ran") as? String == "yes")

        try await click("next", on: page)
        try await eventually { page.url == HostPage.url(for: "/p/mockups/phone.html") }
        #expect(browser.problem == nil)
    }

    @Test func aLinkForANewWindowOpensInPlace() async throws {
        let (browser, page) = try await opened()
        try await click("blank", on: page)
        try await eventually { page.url == HostPage.url(for: "/p/mockups/phone.html") && !page.isLoading }
        // The page's decisions hold the browser weakly, so it must last until here.
        #expect(browser.problem == nil)
        #expect(page.backForwardList.backList.last?.url == HostPage.url(for: index))
    }

    @Test func aPageStillReadsAfterTheHostReconnects() async throws {
        let (host, chat) = try await chat { PageHost(files: files) }
        let reader = chat.pageReader(opening: index)
        _ = try await reader.contents(of: index)
        host.restart()
        try await eventually { host.isConnected }
        #expect(try await reader.contents(of: "/p/mockups/phone.html") == Data("<p>Phone</p>".utf8))
    }

    @Test func theProjectsHomeBoundsItsPages() async throws {
        let (_, chat) = try await chat { PageHost(files: files) }
        _ = try await chat.pageReader(opening: index).contents(of: "/p/mockup.html")

        let reader = chat.pageReader(opening: "/p/mockup.html")
        _ = try await reader.contents(of: "/p/mockups/styles.css")
        await #expect(throws: HostPageError.outOfScope("/q/secret.txt")) { try await reader.contents(of: "/q/secret.txt") }
    }

    @Test func aHostThatCannotResolveFoldersOpensNoPage() async throws {
        let (_, chat) = try await chat { PageHost(files: files, capabilities: ["files"]) }
        await #expect(throws: ConnectionError.self) { try await chat.pageReader(opening: index).contents(of: index) }
    }
}
