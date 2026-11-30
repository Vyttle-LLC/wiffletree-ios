import SwiftUI
import WebKit
import WiffletreeDesignSystem
import WiffletreeKit

/// An HTML file from the host as a web page, with Back, Share and progress. The styles, scripts,
/// images and pages it links to come from the host as the page asks for them, kept while the
/// sheet is open. The page is kept from the web, and a web link opens in Safari only once the person
/// agrees: the mockups this shows are self-contained.
struct PageViewer: View {
    @Environment(LiveHost.self) private var host
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let chat: ProjectChat
    let file: OpenedFile
    @State private var browser: PageBrowser?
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
                    if let page = browser?.page, let previous = page.backForwardList.backList.last {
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
                .safeAreaInset(edge: .bottom) { problem }
                .overlay { webLinkPrompt }
        }
        .task { await open() }
        .onDisappear {
            browser?.close()
            if let shareCopy { chat.removeCopy(shareCopy) }
        }
    }

    /// The name of the page showing.
    private var title: String {
        browser?.page?.url.flatMap(HostPage.path(of:)).map { ($0 as NSString).lastPathComponent } ?? file.name
    }

    @ViewBuilder private var content: some View {
        if let failure {
            ContentUnavailableView(
                "Couldn't open \(file.name)",
                systemImage: "exclamationmark.circle",
                description: Text(host.failureText(failure))
            )
        } else if let page = browser?.page {
            WebView(page)
                // A long press on a web link would load it for its preview.
                .webViewLinkPreviews(.disabled)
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

    /// Why a tapped link did not open, over the page that stays.
    @ViewBuilder private var problem: some View {
        if let problem = browser?.problem {
            Button { browser?.problem = nil } label: {
                Text("Couldn't open the link. \(host.failureText(problem))")
                    .font(.footnote)
                    .foregroundStyle(Tidal.text)
                    .padding(12)
                    .background(Tidal.overlay, in: .rect(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .padding(16)
            .accessibilityHint("Dismisses the message")
        }
    }

    /// Asks before a web link leaves the app. Part of the sheet rather than an alert, which cannot
    /// show while Share does: a link the page asked for then would wait unseen, dropping the rest.
    @ViewBuilder private var webLinkPrompt: some View {
        if let browser, let url = browser.webLink {
            ZStack {
                Color.black.opacity(0.4)
                    .ignoresSafeArea()
                VStack(alignment: .leading, spacing: 12) {
                    Text("Leave for \(url.host() ?? "the web")?")
                        .font(.headline)
                    Text("This page wants to open:")
                        .font(.subheadline)
                    ViewThatFits(in: .vertical) {
                        address(of: url)
                        ScrollView { address(of: url) }
                    }
                    .frame(maxHeight: 240)
                    .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Open in Safari") {
                            browser.webLink = nil
                            openURL(url)
                        }
                        Spacer()
                        Button("Cancel", role: .cancel) { browser.webLink = nil }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .padding(20)
                .background(Tidal.base, in: .rect(cornerRadius: 20))
                .padding(24)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
            }
        }
    }

    private func address(of url: URL) -> some View {
        Text(verbatim: url.absoluteString)
            .font(.footnote.monospaced())
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Reads the file for Share, then shows it as a page, which reads it again from the cache.
    private func open() async {
        let browser = PageBrowser(reader: chat.pageReader(opening: file.path))
        self.browser = browser
        do {
            shareCopy = try chat.copy(of: file.path, holding: try await browser.reader.contents(of: file.path))
            try await browser.open(file.path)
        } catch is CancellationError {
        } catch {
            failure = error
        }
    }
}
