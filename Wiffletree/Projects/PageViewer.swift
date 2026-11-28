import SwiftUI
import WebKit
import WiffletreeDesignSystem
import WiffletreeKit

/// An HTML file from the host as a web page, with Back, Share and progress. The styles, scripts,
/// images and pages it links to come from the host as the page asks for them, kept while the
/// sheet is open. Web links open in Safari and nothing else loads from the web: the mockups this
/// shows are self-contained.
struct PageViewer: View {
    @Environment(LiveHost.self) private var host
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let chat: ProjectChat
    let file: OpenedFile
    @State private var reader: HostPageReader?
    @State private var page: WebPage?
    @State private var shareCopy: URL?
    @State private var failure: (any Error)?

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Tidal.base)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if let page, let previous = page.backForwardList.backList.last {
                        ToolbarItem(placement: .navigation) {
                            Button("Back", systemImage: "chevron.backward") { _ = page.load(previous) }
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                    if let shareCopy {
                        ToolbarItem(placement: .primaryAction) {
                            ShareLink(item: shareCopy)
                        }
                    }
                }
        }
        .task { await open() }
        .onDisappear {
            page?.stopLoading()
            if let reader { Task { await reader.close() } }
            if let shareCopy { chat.removeCopy(shareCopy) }
        }
    }

    /// The name of the page showing.
    private var title: String {
        page?.url.flatMap(HostPage.path(of:)).map { ($0 as NSString).lastPathComponent } ?? file.name
    }

    @ViewBuilder private var content: some View {
        if let failure {
            ContentUnavailableView(
                "Couldn't open \(file.name)",
                systemImage: "exclamationmark.circle",
                description: Text(host.failureText(failure))
            )
        } else if let page {
            WebView(page)
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) {
                    if page.isLoading {
                        ProgressView(value: page.estimatedProgress).progressViewStyle(.linear)
                    }
                }
        } else {
            ProgressView("Loading from \(host.name)…")
        }
    }

    /// Reads the file for Share, then shows it as a page, which reads it again from the cache.
    private func open() async {
        let reader = chat.pageReader(opening: file.path)
        self.reader = reader
        do {
            shareCopy = try chat.copy(of: file.path, holding: try await reader.contents(of: file.path))
            let page = try await WebPage.fromHost(reading: reader, openingLinks: openURL)
            self.page = page
            for try await _ in page.load(HostPage.url(for: file.path)) {}
        } catch is CancellationError {
        } catch {
            failure = error
        }
    }
}

extension WebPage {
    /// A page that loads only from the host, through `reader`, and keeps no website data. Tapped
    /// web links go to `openLinks`.
    static func fromHost(reading reader: HostPageReader, openingLinks openLinks: OpenURLAction) async throws -> WebPage {
        var configuration = Configuration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.urlSchemeHandlers = [URLScheme(HostPage.scheme)!: HostFiles(reader: reader)]
        if let blocker = try await WKContentRuleListStore.default()?.compileContentRuleList(
            forIdentifier: "block-the-web", encodedContentRuleList: blockTheWeb
        ) {
            configuration.userContentController.add(blocker)
        }
        return WebPage(configuration: configuration, navigationDecider: HostNavigation(openLinks: openLinks))
    }

    /// Blocks every load from the web, such as a page's http(s) styles, scripts and sockets. Rule
    /// filters have no `|`, so each scheme pair has its own rule.
    private static let blockTheWeb = #"""
        [{"trigger": {"url-filter": "^https?://"}, "action": {"type": "block"}},
         {"trigger": {"url-filter": "^wss?://"}, "action": {"type": "block"}}]
        """#
}

/// Answers each of the page's requests with the host's file at its path.
private struct HostFiles: URLSchemeHandler {
    let reader: HostPageReader

    func reply(for request: URLRequest) -> AsyncThrowingStream<URLSchemeTaskResult, any Error> {
        AsyncThrowingStream { continuation in
            let read = Task {
                do {
                    guard let url = request.url, let path = HostPage.path(of: url) else { throw HostPageError.notOnHost }
                    let data = try await reader.contents(of: path)
                    try Task.checkCancellation()
                    let mimeType = HostPage.mimeType(of: path)
                    continuation.yield(.response(URLResponse(
                        url: url, mimeType: mimeType, expectedContentLength: data.count,
                        textEncodingName: mimeType.hasPrefix("text/") ? "utf-8" : nil
                    )))
                    continuation.yield(.data(data))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in read.cancel() }
        }
    }
}

/// Lets the page move between the host's files; a tapped web link opens in Safari instead.
private struct HostNavigation: WebPage.NavigationDeciding {
    let openLinks: OpenURLAction

    func decidePolicy(
        for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences
    ) async -> WKNavigationActionPolicy {
        switch action.request.url?.scheme?.lowercased() {
        case HostPage.scheme, "about":
            return .allow
        case "http", "https":
            if action.navigationType == .linkActivated, let url = action.request.url { openLinks(url) }
            return .cancel
        default:
            return .cancel
        }
    }
}
