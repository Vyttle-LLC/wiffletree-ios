import GhosttyTerminal
import SwiftUI
import WiffletreeDesignSystem

/// The terminal itself, with what lies over it and the extras row below. It is laid out before it
/// shows, so that a shell is told the right size as it opens.
struct TerminalPanel: View {
    let model: TerminalScreenModel
    let surface: EngineSurface
    @State private var couldNotOpen = false

    var body: some View {
        VStack(spacing: 0) {
            TerminalViewHolder(model: model, surface: surface, isAttached: model.state == .attached)
                .padding(.horizontal, 12)
                .overlay(alignment: .bottom) {
                    VStack(spacing: 8) {
                        if surface.isStalled { TerminalStalled { model.restart() } }
                        if let link = model.link {
                            TerminalLinkCard(link: link) { open(link) } close: { model.link = nil }
                        }
                    }
                    .padding(12)
                }
            TerminalExtrasRow(model: model)
        }
        .task(id: ObjectIdentifier(surface)) {
            while !Task.isCancelled {
                surface.tick()
                try? await Task.sleep(for: EngineSurface.tick)
            }
        }
        .alert(
            "Paste more than one line?", isPresented: Binding(get: { model.pasteToConfirm != nil }, set: { if !$0 { model.confirmPaste(false) } })
        ) {
            Button("Paste") { model.confirmPaste(true) }
            Button("Cancel", role: .cancel) { model.confirmPaste(false) }
        } message: {
            Text("Each line may run as it is pasted.")
        }
        .alert("Safari couldn’t open the link", isPresented: $couldNotOpen) {}
    }

    private func open(_ link: TerminalLink) {
        model.link = nil
        guard let url = link.inSafari else { return couldNotOpen = true }
        Task { couldNotOpen = await !UIApplication.shared.open(url) }
    }
}

private struct TerminalViewHolder: UIViewRepresentable {
    let model: TerminalScreenModel
    let surface: EngineSurface
    let isAttached: Bool

    func makeUIView(context: Context) -> TerminalView { TerminalView(model: model, surface: surface) }

    func updateUIView(_ view: TerminalView, context: Context) {
        guard isAttached != context.coordinator.wasAttached else { return }
        context.coordinator.wasAttached = isAttached
        // After this update, when the view is in its window.
        Task {
            if isAttached { _ = view.becomeFirstResponder() } else { _ = view.resignFirstResponder() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator {
        var wasAttached = false
    }
}

/// A tapped link, with the whole of where it leads, before anything opens.
struct TerminalLinkCard: View {
    let link: TerminalLink
    let open: () -> Void
    let close: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var hostWidth: CGFloat = 0
    @State private var destinationHeight: CGFloat = 0

    private static let hostLines = 4

    private var hostFont: UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicTypeSize))
        let size = UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: traits).pointSize
        return .monospacedSystemFont(ofSize: size, weight: .semibold)
    }

    var body: some View {
        let font = hostFont
        let columns = Int(hostWidth / ("0" as NSString).size(withAttributes: [.font: font]).width)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "arrow.up.forward.square")
                    .foregroundStyle(Tidal.blue)
                    .accessibilityHidden(true)
                // Outside what scrolls, so its end is in sight beside the way to open it.
                Text(verbatim: Self.unhyphenated(link.host(columns: columns, lines: Self.hostLines)))
                    .accessibilityLabel(link.host)
                    .font(Font(font))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) { hostWidth = $0 }
                Button("Close", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .foregroundStyle(Tidal.subtle)
            }
            .layoutPriority(1)
            ScrollView {
                Text(verbatim: Self.unhyphenated(link.destination))
                    .accessibilityLabel(link.destination)
                    .font(.footnote.monospaced())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { destinationHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: min(destinationHeight, 240))
            Button("Open in Safari", action: open)
                .fontWeight(.semibold)
                .foregroundStyle(Tidal.accent)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .layoutPriority(1)
        }
        .foregroundStyle(Tidal.paper)
        .padding(12)
        .background(Tidal.overlay, in: .rect(cornerRadius: 12))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
        .onAppear { AccessibilityNotification.ScreenChanged().post() }
    }

    /// Breaks anywhere, and nowhere with a hyphen, which would read as the link's own.
    private static func unhyphenated(_ text: String) -> String {
        text.map(String.init).joined(separator: "\u{200b}")
    }
}

private struct TerminalStalled: View {
    let restart: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text("The terminal isn’t answering")
                .font(.subheadline)
                .foregroundStyle(Tidal.paper)
            Spacer(minLength: 0)
            Button("Restart", action: restart)
                .fontWeight(.semibold)
                .foregroundStyle(Tidal.accent)
        }
        .padding(12)
        .background(Tidal.overlay, in: .rect(cornerRadius: 12))
        .accessibilityHint("Drops what it shows. The shell goes on.")
        .onAppear { AccessibilityNotification.Announcement("The terminal isn’t answering").post() }
    }
}

/// The keys a phone's keyboard lacks. It scrolls sideways where it doesn't fit.
struct TerminalExtrasRow: View {
    let model: TerminalScreenModel
    private var keys: TerminalTyping { model.keys }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                key("esc", "Escape") { keys.press(.escape) }
                control
                key("tab", "Tab") { keys.press(.tab) }
                arrow("arrow.left", "Left", .left)
                arrow("arrow.up", "Up", .up)
                arrow("arrow.down", "Down", .down)
                arrow("arrow.right", "Right", .right)
                ForEach([("|", "Pipe"), ("~", "Tilde"), ("/", "Slash"), ("-", "Hyphen")], id: \.0) { text, name in
                    key(text, name) { keys.type(text) }
                }
                Button { model.pasteFromPasteboard() } label: { Image(systemName: "doc.on.clipboard") }
                    .accessibilityLabel("Paste")
            }
            .padding(6)
        }
        .scrollIndicators(.hidden)
        .buttonStyle(ExtraKeyStyle())
        .background(Tidal.surface)
    }

    private func key(_ title: String, _ name: String, _ press: @escaping () -> Void) -> some View {
        Button(title, action: press).accessibilityLabel(name)
    }

    private func arrow(_ systemImage: String, _ name: String, _ key: Key) -> some View {
        Button { keys.press(key) } label: { Image(systemName: systemImage) }
            .buttonRepeatBehavior(.enabled)
            .accessibilityLabel(name)
    }

    /// A tap holds it for the next key, a long press until it is tapped again.
    private var control: some View {
        Text("ctrl")
            .extraKey(isOn: keys.control != .off, isPressed: false)
            .overlay(alignment: .bottom) {
                if keys.control == .locked {
                    Capsule().fill(Tidal.onAccent).frame(width: 18, height: 2).padding(.bottom, 4)
                }
            }
            .onTapGesture { keys.toggleControl() }
            .onLongPressGesture { keys.lockControl() }
            .accessibilityElement()
            .accessibilityLabel("Control")
            .accessibilityValue(keys.control == .off ? "Off" : keys.control == .armed ? "On for the next key" : "Locked")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { keys.toggleControl() }
            .accessibilityAction(named: "Lock") { keys.lockControl() }
    }
}

private struct ExtraKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.extraKey(isOn: false, isPressed: configuration.isPressed)
    }
}

extension View {
    fileprivate func extraKey(isOn: Bool, isPressed: Bool) -> some View {
        font(.callout.monospaced().weight(.medium))
            .foregroundStyle(isOn ? Tidal.onAccent : Tidal.paper)
            .padding(.horizontal, 8)
            .frame(minWidth: 38, minHeight: 36)
            .background(isOn ? Tidal.accent : Tidal.edge, in: .rect(cornerRadius: 7))
            .opacity(isPressed ? 0.6 : 1)
            .contentShape(.rect)
    }
}
