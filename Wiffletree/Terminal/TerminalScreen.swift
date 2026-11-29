import SwiftUI
import WiffletreeDesignSystem

extension View {
    /// Shows a host's terminal over the whole screen.
    func terminalScreen(_ model: Binding<TerminalScreenModel?>, of terminal: HostTerminal?, on host: LiveHost?) -> some View {
        modifier(TerminalCover(model: model, terminal: terminal, host: host))
    }
}

private struct TerminalCover: ViewModifier {
    @Environment(\.chatsOpened) private var chatsOpened
    @Binding var model: TerminalScreenModel?
    let terminal: HostTerminal?
    let host: LiveHost?

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $model, onDismiss: { terminal?.closedScreen() }) { TerminalScreen(model: $0, host: host) }
            // A chat opened from elsewhere leaves the terminal, which would lie over it.
            .onChange(of: chatsOpened) { model = nil }
    }
}

/// A host's terminal, always Tidal dark. The terminal itself is drawn in the middle.
struct TerminalScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let model: TerminalScreenModel
    /// For how it is reached, in words: nothing here reaches a terminal through it.
    var host: LiveHost?
    @State private var isEnding = false
    @State private var endError: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                if let refused = model.typingRefused { TerminalTypingRefused(words: refused) }
                if !model.inputDropped.isEmpty {
                    Button { model.dismissInputDropped() } label: {
                        VStack(spacing: 8) {
                            ForEach(model.inputDropped, id: \.self) { TerminalTypingRefused(words: $0) }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Hides this message")
                }
                ZStack {
                    terminal
                    content
                }
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Tidal.deepTeal)
                .navigationTitle("Terminal")
                .navigationSubtitle(subtitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: {
                            // Not a Label, of which a toolbar shows the icon alone.
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                Text(verbatim: model.hostName)
                            }
                        }
                        .tint(Tidal.accent)
                        .accessibilityLabel(model.hostName)
                    }
                    if model.holdsShell {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("End", role: .destructive) { isEnding = true }
                                .tint(Tidal.red)
                        }
                    }
                }
        }
        .environment(\.colorScheme, .dark)
        .privacyCover("Terminal on \(model.hostName)")
        .onAppear { model.show(isActive: scenePhase == .active) }
        .onDisappear { model.hide() }
        .onChange(of: scenePhase) { _, phase in
            model.setActive(phase == .active)
            if phase == .background { model.appWentToBackground() }
        }
        .confirmationDialog("End this terminal?", isPresented: $isEnding, titleVisibility: .visible) {
            Button("End terminal", role: .destructive) {
                Task { endError = await model.end() }
            }
        } message: {
            Text("This ends the shell. A program that detached itself or ran under sudo may go on.")
        }
        .alert("Couldn’t end the terminal", isPresented: Binding(get: { endError != nil }, set: { if !$0 { endError = nil } })) {
        } message: {
            Text(endError ?? "")
        }
    }

    private var isAttached: Bool { model.state == .attached }

    private var subtitle: String {
        switch model.state {
        case .opening, .askingFaceID: "Opening…"
        case .reattaching: "Reconnecting…"
        case .attached:
            (model.surface as? EngineSurface).map { $0.columns > 0 ? "\($0.columns)×\($0.rows)" : "" } ?? ""
        case .ended: "Ended"
        case .faceIDFailed, .keyLost, .networkNotAllowed, .refused: ""
        }
    }

    /// The terminal, laid out but hidden unless attached: what it showed stays out of sight until
    /// Face ID or the token said who came back.
    @ViewBuilder private var terminal: some View {
        if let surface = model.surface as? EngineSurface {
            VStack(spacing: 6) {
                if let banner = model.banner {
                    TerminalBanner(banner: banner) { model.dismissBanner() }
                } else {
                    TerminalStrip(hostName: model.hostName, host: host)
                }
                TerminalPanel(model: model, surface: surface).id(ObjectIdentifier(surface))
            }
            .opacity(isAttached ? 1 : 0)
            .allowsHitTesting(isAttached)
            .accessibilityHidden(!isAttached)
        }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .opening, .askingFaceID, .reattaching: PrivacyCoverView(title: "Terminal on \(model.hostName)")
        case .attached: EmptyView()
        case .faceIDFailed(let words):
            TerminalMessage(systemImage: "faceid", title: "Face ID is needed", detail: words, action: "Try again") { model.tryAgain() }
        case .keyLost:
            TerminalMessage(
                systemImage: "faceid", title: "Set up Terminal again",
                detail: "Face ID changed on this iPhone, so its key can’t be used any more. Set Terminal up again in \(model.hostName)’s settings.",
                action: "Close") { dismiss() }
        case .networkNotAllowed:
            TerminalMessage(
                systemImage: "network.badge.shield.half.filled", title: "Connect to your VPN",
                detail: "\(model.hostName) allows Terminal only from the networks chosen in its Remote access settings, and this iPhone isn’t on one. \(TerminalWords.keepsRunning)",
                action: "Try again") { model.tryAgain() }
        case .refused(let words):
            TerminalMessage(systemImage: "exclamationmark.triangle", title: "Terminal didn’t open", detail: words, action: "Try again") { model.tryAgain() }
        case .ended(let words):
            TerminalMessage(systemImage: words.systemImage, title: words.title, detail: words.detail, action: words.next) { model.openAnother() }
        }
    }
}

/// What the screen says in place of a terminal.
struct TerminalMessage: View {
    let systemImage: String
    let title: String
    let detail: String
    var action: String?
    var run: () -> Void = {}
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.largeTitle)
                    .foregroundStyle(Tidal.subtle)
                    .frame(width: 64, height: 64)
                    .background(Tidal.surface, in: .rect(cornerRadius: 18))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: detail)
                    .font(.subheadline)
                    .foregroundStyle(Tidal.subtle)
                if let action {
                    Button(action, action: run)
                        .buttonStyle(.tidal(.filled))
                        .frame(maxWidth: 280)
                        .padding(.top, 10)
                }
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(Tidal.paper)
            .padding(32)
            .frame(maxWidth: .infinity)
            .frame(minHeight: height)
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// The terminal's tile: the dark of the terminal itself in either appearance.
struct TerminalTile: View {
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: "terminal")
            .font(.system(size: size / 2))
            .foregroundStyle(Tidal.paper)
            .frame(width: size, height: size)
            .background(Tidal.deepTeal, in: .rect(cornerRadius: size * 0.27))
            .accessibilityHidden(true)
    }
}

/// Says that what was typed was not taken, whatever else the screen shows.
private struct TerminalTypingRefused: View {
    let words: String

    var body: some View {
        Label(words, systemImage: "exclamationmark.triangle")
            .font(.footnote)
            .foregroundStyle(Tidal.paper)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Tidal.tintYellow, in: .rect(cornerRadius: 10))
            .padding(.horizontal, 12)
            .onAppear { AccessibilityNotification.Announcement(words).post() }
    }
}

/// Which Mac this is, and how it is reached.
private struct TerminalStrip: View {
    let hostName: String
    let host: LiveHost?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "desktopcomputer")
                .foregroundStyle(Tidal.cyan)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { words }
                VStack(alignment: .leading, spacing: 2) { words }
            }
        }
        .font(.footnote)
        .foregroundStyle(Tidal.subtle)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Tidal.surface, in: .rect(cornerRadius: 9))
        .padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var words: some View {
        Text("On \(Text(verbatim: hostName).fontWeight(.semibold).foregroundStyle(Tidal.paper))")
            .lineLimit(1)
        Spacer(minLength: 0)
            .frame(maxHeight: 0)
        if let host { Text(host.status.title).lineLimit(1) }
    }
}

private struct TerminalBanner: View {
    let banner: TerminalScreenModel.Banner
    let dismiss: () -> Void

    var body: some View {
        Button(action: dismiss) {
            Label(text, systemImage: systemImage)
                .font(.footnote)
                .foregroundStyle(Tidal.paper)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(tint, in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .accessibilityHint("Hides this message")
    }

    private var text: String {
        switch banner {
        case .back(let minutes): "Back after \(minutes) min · nothing was missed"
        case .outputLost: "Some earlier output was dropped while you were away"
        case .restarted: "The terminal was restarted here. Press return for a new prompt"
        }
    }

    private var isGood: Bool { if case .back = banner { true } else { false } }
    private var systemImage: String { isGood ? "checkmark" : "exclamationmark.triangle" }
    private var tint: Color { isGood ? Tidal.tintGreen : Tidal.tintYellow }
}
