import SwiftUI
import WiffletreeDesignSystem
import WiffletreeKit

/// What an Inbox note about terminals says, in the Mac's words.
struct TerminalNoteWords: Equatable {
    /// Nil for a kind this app does not know, of which nothing is said.
    let title: String?
    var detail: String?
    var isRed = false

    init(_ note: TerminalNote, hostName: String) {
        let device = PlainName.of(note.deviceName, shortID: note.shortID)
        let network = note.network.map(PlainName.of)
        switch note.kind {
        case .opened:
            let at = Date(timeIntervalSince1970: Double(note.at) / 1000).formatted(date: .omitted, time: .shortened)
            title = "Terminal opened from \(device) at \(at)"
            detail = "Not you? Turn it off here, then remove the device on \(hostName)."
        case .turnedOff:
            let by = PlainName.of(note.turnedOffBy ?? "", shortID: note.byShortID ?? "")
            title = "\(by) turned off Terminal for \(device)"
        case .keyAllowed:
            title = "Terminal was allowed on \(device)"
            detail = "It was allowed on \(hostName)."
        case .networkAdded:
            title = "Terminal was allowed from the network \(network ?? "")"
        case .notAllowed:
            let what = if let more = note.more {
                more == 1 ? "1 more key or network" : "\(more) more keys and networks"
            } else if let network {
                "the network \(network)"
            } else {
                "a Terminal key for \(device)"
            }
            title = "Something put \(what) in Wiffletree’s store"
            detail = "It is not allowed on \(hostName) and does nothing. Look at Remote access there."
            isRed = true
        case .notSaved:
            if let network {
                title = "Removing the network \(network) was not saved."
                detail = "If it is still listed, remove it again."
            } else {
                title = "Taking Terminal away from \(device) was not saved."
                detail = "If it is still allowed, take it away again."
            }
            isRed = true
        case .notRecorded:
            let lost = note.more ?? 0
            title = "\(lost) \(lost == 1 ? "record" : "records") about Terminal could not be written"
            isRed = true
        case .unknown:
            title = nil
        }
    }
}

extension Snapshot {
    var terminalNotes: [TerminalNote] {
        workspaceNotes.compactMap { if case .terminal(let note) = $0 { note } else { nil } }
    }
}

/// The Inbox's section of them. A phone can dismiss none.
struct TerminalNotesSection: View {
    let notes: [TerminalNote]
    let hostName: String
    /// Nil where this iPhone can't look at who has Terminal.
    let showAccess: (() -> Void)?

    var body: some View {
        Section {
            ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                TerminalNoteCard(words: TerminalNoteWords(note, hostName: hostName), hostName: hostName, showAccess: showAccess)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            // A row: a plain list draws a footer over the cards, on a ground of its own.
            Text("These stay until you dismiss them on \(hostName). A phone can’t dismiss them.")
                .font(.footnote)
                .foregroundStyle(Tidal.subtle)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        } header: {
            // On the list's ground, since the cards scroll under it.
            Text("Terminal")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(Tidal.base)
                .listRowInsets(EdgeInsets())
        }
    }
}

struct TerminalNoteCard: View {
    let words: TerminalNoteWords
    let hostName: String
    let showAccess: (() -> Void)?

    private var leadsToAccess: Bool { showAccess != nil && words.title != nil && !words.isRed }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            TerminalTile()
            VStack(alignment: .leading, spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "\(hostName) · Terminal")
                        .font(.footnote)
                        .foregroundStyle(Tidal.subtle)
                    if let title = words.title {
                        Text(verbatim: title)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(words.isRed ? Tidal.red : Tidal.text)
                    }
                    if let detail = words.detail, leadsToAccess || words.isRed {
                        Text(verbatim: detail)
                            .font(.subheadline)
                            .foregroundStyle(Tidal.subtle)
                    }
                }
                .accessibilityElement(children: .combine)
                if leadsToAccess, let showAccess {
                    Button("Terminal access…", action: showAccess)
                        .buttonStyle(.borderless)
                        .tint(Tidal.accent)
                        .padding(.top, 6)
                }
            }
            Spacer(minLength: 0)
        }
        .card()
    }
}
