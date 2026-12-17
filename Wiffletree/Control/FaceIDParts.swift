import SwiftUI
import WiffletreeDesignSystem
import WiffletreeKit

extension FaceIDLine.Icon {
    var systemImage: String {
        switch self {
        case .faceID: "faceid"
        case .warning: "exclamationmark.triangle"
        case .eye: "eye"
        case .offline: "wifi.slash"
        case .clock: "clock"
        case .qr: "qrcode"
        case .check: "checkmark.circle"
        }
    }
}

/// A line that says why something was not done, with the one thing a tap does next.
struct FaceIDLineView: View {
    let line: FaceIDLine
    var act: ((FaceIDLine.Action) -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: line.icon.systemImage)
                .font(.title3)
                .foregroundStyle(line.icon == .warning ? Tidal.yellow : Tidal.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: line.title).font(.subheadline.weight(.semibold))
                if !line.text.isEmpty {
                    Text(verbatim: line.text).font(.subheadline).foregroundStyle(Tidal.subtle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if let action = line.action, let title = line.actionTitle, let act {
                Button(title) { act(action) }
                    .font(.subheadline.weight(.semibold))
                    .tint(Tidal.accent)
                    .buttonStyle(.borderless)
            }
        }
        .foregroundStyle(Tidal.text)
        .padding(12)
        .background(Tidal.surface, in: .rect(cornerRadius: 12))
    }
}

/// The warnings that a host's switch changed, each with its own Dismiss on this iPhone only.
struct SwitchWarningsView: View {
    let control: HostControl
    /// Above a conversation the warnings take at most this height, and scroll.
    var maxHeight: CGFloat?

    var body: some View {
        if !control.warnings.isEmpty {
            if let maxHeight {
                ScrollView { list }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: maxHeight)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                list
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            if control.warnings.count > 1 {
                Text(verbatim: "\(control.warnings.count) warnings")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Tidal.subtle)
            }
            ForEach(control.warnings, id: \.number) { warning in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Tidal.yellow)
                            .accessibilityHidden(true)
                        Text(verbatim: FaceIDWords.warning(warning, host: control.hostName))
                            .font(.subheadline)
                            .foregroundStyle(Tidal.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button("Dismiss") { control.dismiss(warning) }
                        .font(.subheadline.weight(.semibold))
                        .tint(Tidal.accent)
                        .buttonStyle(.borderless)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(12)
                .background(Tidal.yellow.opacity(0.12), in: .rect(cornerRadius: 12))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

extension Snapshot {
    var controlNotes: [ControlNote] {
        workspaceNotes.compactMap { if case .control(let note) = $0 { note } else { nil } }
    }
}

/// The Inbox's notes about Face ID for Control. No button, no swipe: only the Mac dismisses them.
struct ControlNotesSection: View {
    let notes: [ControlNote]
    let hostName: String

    /// Only a "not saved" note is taken back by the host, once the change is saved.
    var footer: String {
        let dismiss = "Only \(hostName) can dismiss these."
        guard notes.contains(where: { $0.kind == .notSaved }) else { return dismiss }
        return "\(dismiss) Saving that change later takes its \"not saved\" note away."
    }

    var body: some View {
        Section {
            ForEach(notes) { note in
                if let words = ControlNoteWords(note, host: hostName) {
                    ControlNoteCard(words: words, hostName: hostName)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            Text(verbatim: footer)
                .font(.footnote)
                .foregroundStyle(Tidal.subtle)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        } header: {
            Text("Face ID for Control")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(Tidal.base)
                .listRowInsets(EdgeInsets())
        }
    }
}

struct ControlNoteCard: View {
    let words: ControlNoteWords
    let hostName: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "faceid")
                .font(.title3)
                .foregroundStyle(Tidal.accent)
                .frame(width: 34, height: 34)
                .background(Tidal.accent.opacity(0.12), in: .rect(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "\(hostName) · Face ID").font(.footnote).foregroundStyle(Tidal.subtle)
                Text(verbatim: words.title).font(.callout.weight(.semibold)).foregroundStyle(Tidal.text)
                Text(verbatim: words.detail).font(.subheadline).foregroundStyle(Tidal.subtle)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
        }
        .card()
    }
}
