import Foundation
import Network
import Observation
import WebKit
import WiffletreeKit

/// What becomes of a page's navigation.
enum PageNavigation: Equatable {
    case allow
    /// A host page meant for a new window, which the sheet does not have.
    case openInPlace(URL)
    /// A web link, opened only once the person agrees: a script can activate a link too.
    case ask(URL)
    case cancel

    init(to url: URL?, isLink: Bool, opensNewWindow: Bool) {
        switch (url, url?.scheme?.lowercased()) {
        case (let url?, HostPage.scheme):
            self = opensNewWindow ? .openInPlace(url) : .allow
        case (let url?, "http"), (let url?, "https"):
            self = isLink ? .ask(url) : .cancel
        default:
            self = .cancel
        }
    }
}

/// One viewer's web page, its files read from the host by `reader`. It keeps no website data, and
/// the web is blocked for it as `keptFromTheWeb()` says.
@MainActor
@Observable
final class PageBrowser {
    let reader: HostPageReader
    private(set) var page: WebPage?
    /// The web link waiting for the person to agree to leave the app. While one waits, the page's
    /// further links are dropped, so a page can neither replace what is shown nor queue more.
    var webLink: URL?
    /// Why the page last asked for did not open.
    var problem: (any Error)?

    init(reader: HostPageReader) {
        self.reader = reader
    }

    func open(_ path: String) async throws {
        var configuration = try await Self.keptFromTheWeb()
        let files = HostFiles(reader: reader) { [weak self] in self?.problem = $0 }
        configuration.urlSchemeHandlers = [URLScheme(HostPage.scheme)!: files]
        try Task.checkCancellation()
        let page = WebPage(configuration: configuration, navigationDecider: Navigations { [weak self] in
            self?.follow($0) ?? .cancel
        })
        self.page = page
        _ = page.load(HostPage.url(for: path))
    }

    /// A page's settings but for its files. Each line blocks what the others may not, so some
    /// routes to the web are blocked more than once.
    static func keptFromTheWeb() async throws -> WebPage.Configuration {
        var configuration = WebPage.Configuration()
        configuration.websiteDataStore = .nonPersistent()
        // WebKit connects to a web link, and resolves its host, before it asks whether to follow
        // it. A proxy that is not there keeps it from both, except for loopback, the phone's own
        // addresses and IPv4 link-local ones (169.254.x.x), which go around a proxy.
        configuration.websiteDataStore.proxyConfigurations = [deadProxy]
        // Blocks loads that go to WebKit's network process and its early connections to links,
        // even to addresses that go around the proxy. Despite its name, files from the host and
        // data: URLs still load; blob: URLs do not.
        configuration.loadsSubresources = false
        // Takes WebRTC and WebTransport, which content rules do not cover, from the page, its
        // frames and its workers. Takes with them WebGL, WebAssembly, XSLTProcessor, FileReader,
        // indexedDB, HEIC images and PDFs. Only ever set true: on iOS setting false without the
        // web-browser entitlement raises an exception.
        configuration.defaultNavigationPreferences.isLockdownModeEnabled = true
        // Without the blocker the page could reach the web, so it does not open.
        guard let blocker = try await WKContentRuleListStore.default()?.compileContentRuleList(
            forIdentifier: "block-the-web", encodedContentRuleList: blockTheWeb
        ) else { throw WKError(.contentRuleListStoreCompileFailed) }
        configuration.userContentController.add(blocker)
        return configuration
    }

    func close() {
        page?.stopLoading()
        Task { [reader] in await reader.close() }
    }

    private func follow(_ navigation: PageNavigation) -> WKNavigationActionPolicy {
        switch navigation {
        case .allow:
            problem = nil
            return .allow
        case .openInPlace(let url):
            _ = page?.load(url)
        case .ask(let url):
            if webLink == nil { webLink = url }
        case .cancel:
            break
        }
        return .cancel
    }

    private static let deadProxy: ProxyConfiguration = {
        var proxy = ProxyConfiguration(socksv5Proxy: .hostPort(host: "127.0.0.1", port: 1))
        proxy.allowFailover = false
        return proxy
    }()

    /// Blocks every load from the web, such as a page's http(s) styles, scripts and sockets. Rule
    /// filters have no `|`, so each scheme pair has its own rule.
    private static let blockTheWeb = #"""
        [{"trigger": {"url-filter": "^https?://"}, "action": {"type": "block"}},
         {"trigger": {"url-filter": "^wss?://"}, "action": {"type": "block"}}]
        """#
}

/// Answers each of the page's requests with the host's file at its path, and says when a whole
/// page could not be read.
private struct HostFiles: URLSchemeHandler {
    let reader: HostPageReader
    let onPageFailure: @MainActor @Sendable (any Error) -> Void

    func reply(for request: URLRequest) -> AsyncThrowingStream<URLSchemeTaskResult, any Error> {
        AsyncThrowingStream { continuation in
            let read = Task {
                do {
                    guard let url = request.url, let path = HostPage.path(of: url) else { throw HostPageError.notOnHost }
                    let data = try await reader.contents(of: path)
                    try Task.checkCancellation()
                    let mimeType = HostPage.mimeType(of: path)
                    if request.url == request.mainDocumentURL, Self.isUnshowable(mimeType) {
                        throw HostPageError.notShowable(path)
                    }
                    continuation.yield(.response(URLResponse(
                        url: url, mimeType: mimeType, expectedContentLength: data.count,
                        textEncodingName: mimeType.hasPrefix("text/") ? "utf-8" : nil
                    )))
                    continuation.yield(.data(data))
                    continuation.finish()
                } catch {
                    if request.url == request.mainDocumentURL, !(error is CancellationError), !Task.isCancelled {
                        await onPageFailure(error)
                    }
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in read.cancel() }
        }
    }

    /// Whether a page of this type would show nothing: a file that is no page, or one that Lockdown
    /// Mode does not show, though WebKit says it can.
    private static func isUnshowable(_ mimeType: String) -> Bool {
        ["application/octet-stream", "application/pdf", "image/heic"].contains(mimeType) || mimeType.hasPrefix("font/")
    }
}

private struct Navigations: WebPage.NavigationDeciding {
    let follow: (PageNavigation) -> WKNavigationActionPolicy

    func decidePolicy(
        for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences
    ) async -> WKNavigationActionPolicy {
        follow(PageNavigation(
            to: action.request.url, isLink: action.navigationType == .linkActivated, opensNewWindow: action.target == nil
        ))
    }
}
