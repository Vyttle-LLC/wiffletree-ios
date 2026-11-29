import SwiftUI
import WiffletreeDesignSystem

extension View {
    /// Shows a host's terminal over the whole screen.
    func terminalScreen(_ model: Binding<TerminalScreenModel?>, of terminal: HostTerminal) -> some View {
        fullScreenCover(item: model, onDismiss: { terminal.closedScreen() }) { TerminalScreen(model: $0) }
    }
}

/// A host's terminal, always Tidal dark. The terminal itself is drawn in the middle.
struct TerminalScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let model: TerminalScreenModel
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
                content
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Tidal.deepTeal)
                .navigationTitle("Terminal")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(model.hostName, systemImage: "chevron.left") { dismiss() }
                    }
                    if model.holdsShell {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("End", role: .destructive) { isEnding = true }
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

    @ViewBuilder private var content: some View {
        switch model.state {
        case .opening: ProgressView("Opening…")
        case .askingFaceID: ProgressView("Face ID")
        case .reattaching: ProgressView("Reconnecting…")
        case .attached:
            VStack(spacing: 0) {
                if let banner = model.banner { TerminalBanner(banner: banner) { model.dismissBanner() } }
                // The terminal view goes here.
                Spacer()
            }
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
                detail: "\(model.hostName) allows Terminal only from the networks chosen in its Remote access settings, and this iPhone isn’t on one. A session you left open keeps running for up to 10 minutes.",
                action: "Try again") { model.tryAgain() }
        case .refused(let words):
            TerminalMessage(systemImage: "exclamationmark.triangle", title: "Terminal didn’t open", detail: words, action: "Try again") { model.tryAgain() }
        case .ended(let words):
            switch words.next {
            case .open(let title):
                TerminalMessage(systemImage: words.systemImage, title: words.title, detail: words.detail, action: title) { model.openAnother() }
            case .none:
                TerminalMessage(systemImage: words.systemImage, title: words.title, detail: words.detail)
            }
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
        }
    }

    private var systemImage: String { banner == .outputLost ? "exclamationmark.triangle" : "checkmark" }
    private var tint: Color { banner == .outputLost ? Tidal.tintYellow : Tidal.tintGreen }
}
