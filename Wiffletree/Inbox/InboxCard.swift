import SwiftUI
import WiffletreeDesignSystem
import WiffletreeKit

/// One open item: where it comes from, what it asks, and its actions. The glyph and words say
/// the kind, so the accent is only on the actions.
struct InboxCard: View {
    let item: InboxItem
    let model: InboxModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.showSection) private var showSection

    private var ownWords: Binding<String> {
        Binding(get: { model.ownWords(for: item) }, set: { model.setOwnWords($0, for: item) })
    }

    private var isSending: Bool { model.sending.contains(item.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label("\(item.projectName) · \(item.kindTitle)", systemImage: item.systemImage)
                .labelStyle(.tight)
                .font(.footnote)
                .foregroundStyle(Tidal.subtle)
                .padding(.bottom, 6)
            Text(item.title)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Tidal.text)
                .padding(.bottom, 4)
            if let detail = item.detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Tidal.subtle)
            }
            if let marked = item.marked {
                MarkedWords(marked: marked)
                    .padding(.top, 4)
            }
            if item.handCheck != nil {
                HandCheckFacts(item: item, canAnswer: model.canAnswer)
            }
            PublishWordsRow(words: item.words)
            if model.canAnswer {
                actions
                    .padding(.top, 12)
                    .disabled(isSending)
                    .opacity(isSending ? 0.5 : 1)
            }
            if isSending {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Sending to \(model.host.name)…")
                }
                .font(.footnote)
                .foregroundStyle(Tidal.subtle)
                .padding(.top, 8)
            }
            if let answer = model.unsentAnswer(to: item) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Not sent: \(title(of: answer))")
                        .foregroundStyle(Tidal.subtle)
                    Spacer(minLength: 8)
                    Button("Send") { Task { await model.sendUnsent(item) } }
                        .fontWeight(.semibold)
                        .foregroundStyle(model.unsentBlock == nil ? Tidal.accent : Tidal.subtle.opacity(0.5))
                        .buttonStyle(.borderless)
                        .disabled(model.unsentBlock != nil)
                }
                .font(.footnote)
                .padding(.top, 8)
                if let block = model.unsentBlock {
                    Text(block)
                        .font(.footnote)
                        .foregroundStyle(Tidal.subtle)
                }
            }
            if let line = model.lines[item.id] {
                FaceIDLineView(line: line) { action in
                    switch action {
                    case .settings: if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    case .setUp: showSection(.settings)
                    default: Task { await model.sendUnsent(item) }
                    }
                }
                .padding(.top, 8)
            } else if let error = model.errors[item.id] {
                Label(error, systemImage: "exclamationmark.triangle")
                    .labelStyle(.tight)
                    .font(.footnote)
                    .foregroundStyle(Tidal.red)
                    .padding(.top, 8)
            }
        }
        // A list row offers the card a height. A stack offered one shares it out among its texts
        // and cuts those whose share is too small, and the row then shrinks to what is left.
        .fixedSize(horizontal: false, vertical: true)
        .card()
    }

    /// An answer in the words of the button that sent it, or else as it is.
    private func title(of answer: String) -> String {
        if item.isQuestion { return answer }
        return answer == InboxModel.approved ? item.approveTitle : "Deny"
    }

    @ViewBuilder
    private var actions: some View {
        switch item.kind {
        case .question:
            VStack(alignment: .leading, spacing: 8) {
                ForEach(item.attention.options, id: \.self) { option in
                    Button(option) { Task { await model.answer(item, with: option) } }
                        .buttonStyle(OptionButtonStyle())
                }
                ownWordsField
            }
        case .merge(isProtected: true, let url):
            VStack(alignment: .leading, spacing: 6) {
                if let url {
                    Link("Open in GitHub", destination: url)
                        .buttonStyle(SmallButtonStyle(kind: .filled))
                }
                Text("It merges into a protected branch, so only you merge it, on GitHub.")
                    .font(.footnote)
                    .foregroundStyle(Tidal.subtle)
            }
        case .publish, .merge, .approval:
            // Side by side, accessibility sizes break a title in the middle of its word.
            let buttons = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            buttons {
                Button("Deny") { Task { await model.deny(item) } }
                    .buttonStyle(SmallButtonStyle(kind: .gray))
                Button(item.approveTitle) { Task { await model.approve(item) } }
                    .buttonStyle(SmallButtonStyle(kind: .filled))
            }
        }
    }

    private var ownWordsField: some View {
        HStack(spacing: 8) {
            TextField(
                "Answer in your own words",
                text: ownWords,
                prompt: Text("Answer in your own words…").foregroundStyle(Tidal.accent),
                axis: .vertical
            )
                .font(.subheadline)
                .foregroundStyle(Tidal.text)
                // The prompt wraps only into the lines the empty field has.
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3... : 1...)
            if !ownWords.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("Send", systemImage: "arrow.up.circle.fill", action: sendOwnWords)
                    .labelStyle(.iconOnly)
                    .font(.title2)
                    .foregroundStyle(Tidal.accent)
                    .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 2)
        .padding(.top, 4)
    }

    private func sendOwnWords() {
        let words = ownWords.wrappedValue
        Task { await model.answer(item, with: words) }
    }
}

/// What a hand check is about and what an answer does, in the app's own words.
private struct HandCheckFacts: View {
    let item: InboxItem
    let canAnswer: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let place = item.handCheckPlace { Text(verbatim: place) }
            if let url = item.handCheckURL {
                Link("Open on GitHub", destination: url)
                    .fontWeight(.semibold)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(Tidal.accent)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                    .buttonStyle(.borderless)
            }
            Text(verbatim: HandCheck.consequence)
            if canAnswer { Text(verbatim: HandCheck.dismissal) }
        }
        .font(.subheadline)
        .foregroundStyle(Tidal.subtle)
        .padding(.top, 8)
    }
}

/// A question's choice: the accent on its tint, full width.
private struct OptionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .foregroundStyle(Tidal.accent)
            .background(Tidal.tintAccent, in: .rect(cornerRadius: 10))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// The mockups' small capsule button, sharing its row equally. A title that wraps keeps its
/// corners, where a taller capsule's round ends would cut across it.
private struct SmallButtonStyle: ButtonStyle {
    enum Kind { case filled, gray }
    let kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 34)
            .foregroundStyle(kind == .filled ? Tidal.onAccent : Tidal.text)
            .background(kind == .filled ? Tidal.accent : Tidal.overlay, in: .rect(cornerRadius: 17))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
