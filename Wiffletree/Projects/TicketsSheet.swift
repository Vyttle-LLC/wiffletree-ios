import SwiftUI
import WiffletreeDesignSystem
import WiffletreeKit

/// The line pinned above a project's conversation, "Tickets · 3 in progress, 4 done", saying
/// when a ticket needs you (design call 15). Tapping it opens the tickets sheet.
struct PinnedTicketsLine: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let table: TicketTable
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Text("\(Text("Tickets").fontWeight(.semibold).foregroundStyle(Tidal.text)) · \(table.summary)")
                        .foregroundStyle(Tidal.subtle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !table.needingYou.isEmpty {
                        NeedsYouMark(text: "\(table.needingYou.count) needs you")
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Tidal.muted)
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Tidal.surface, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Tidal.edge, lineWidth: 0.5))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Lists the tickets")
    }
}

/// The desktop's pinned tickets panel as a sheet (design calls 16–20): tickets in progress, then
/// the done ones folded. A row's pull request link opens GitHub; the rest of it pushes the
/// ticket's detail inside the sheet. It follows the snapshot while open.
struct TicketsSheet: View {
    @Environment(LiveHost.self) private var host
    @Environment(HumanMerges.self) private var merges
    @Environment(\.dismiss) private var dismiss
    @Environment(\.showSection) private var showSection
    let coordinatorID: String
    @State private var isShowingDone = false

    var body: some View {
        NavigationStack {
            let table = host.snapshot?.ticketTable(of: coordinatorID, ready: host.ready)
            TidalList {
                if let table {
                    Section {
                        ForEach(table.inProgress) { row($0, in: table) }
                        if table.doneCount > 0 && !isShowingDone {
                            doneToggle(table)
                        }
                    } header: {
                        TicketsHeader(table: table)
                    }
                    if table.doneCount > 0 && isShowingDone {
                        Section {
                            ForEach(table.readyElsewhere, id: \.ticketID) { ReadyElsewhereRow(answer: $0, standing: merges.standing($0)) }
                            ForEach(table.done) { row($0, in: table) }
                        } header: {
                            doneToggle(table)
                        } footer: {
                            if table.archivedCount > 0 {
                                Text("\(table.archivedCount) more in the archive on the Mac.")
                            }
                        }
                    }
                }
                Section {
                } footer: {
                    Text("Planned tickets without an open pull request are not listed until work starts, as on the desktop.")
                }
            }
            .navigationTitle("Tickets")
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: ProjectRoute.self) { route in
                if case .ticket(let id) = route { TicketDetailView(ticketID: id) }
            }
        }
        .modifier(ShowsTickets())
        // Leading to the Inbox from a ticket closes the sheet first.
        .environment(\.showSection, ShowSectionAction { [dismiss, showSection] section in
            dismiss()
            showSection(section)
        })
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Tidal.base)
    }

    private func row(_ ticket: Ticket, in table: TicketTable) -> TicketRow {
        TicketRow(ticket: ticket, needsYou: table.needsYou(ticket), standing: merges.standing(of: ticket))
    }

    /// "› 4 done", which unfolds the done tickets, saying when one of them needs you.
    private func doneToggle(_ table: TicketTable) -> some View {
        Button {
            withAnimation(.snappy) { isShowingDone.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isShowingDone ? "chevron.down" : "chevron.right")
                    .font(.footnote.weight(.semibold))
                Text("\(table.doneCount) done")
                Spacer()
                if table.doneNeedingYou > 0 {
                    NeedsYouMark(text: "\(table.doneNeedingYou) needs you")
                }
            }
            .font(.subheadline)
            .foregroundStyle(Tidal.subtle)
            .textCase(nil)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(isShowingDone ? "Hides the done tickets" : "Lists the done tickets")
    }
}

/// The sheet's title and counts: on one line, or the counts under the title when they don't fit.
struct TicketsHeader: View {
    let table: TicketTable

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text("\(title) · \(table.summary)")
                .lineLimit(1)
            VStack(alignment: .leading, spacing: 2) {
                title
                Text(table.summary)
            }
        }
        .font(.subheadline)
        .foregroundStyle(Tidal.subtle)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textCase(nil)
        .padding(.top, 12)
    }

    private var title: Text {
        Text("Tickets").font(.headline).foregroundStyle(Tidal.text)
    }
}

/// One ticket: its title, then its status word in its colour and its pull request, one under the
/// other at the accessibility sizes, then the host's answer about the pull request.
struct TicketRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL
    let ticket: Ticket
    let needsYou: Bool
    var standing: PullRequestAnswer.Standing?

    var body: some View {
        NavigationLink(value: ProjectRoute.ticket(id: ticket.id)) {
            VStack(alignment: .leading, spacing: 2) {
                pair {
                    Text(ticket.title).foregroundStyle(Tidal.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if needsYou { NeedsYouMark(text: "Needs you") }
                }
                pair {
                    Text(ticket.statusWord).foregroundStyle(ticket.statusRole.tone.color)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    pullRequest
                }
                .font(.subheadline)
                if let standing { StandingLine(standing: standing) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var pair: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
    }

    @ViewBuilder private var pullRequest: some View {
        if let url = ticket.pullRequest.flatMap({ URL(string: $0.url) }) {
            Button { openURL(url) } label: {
                Text("\(Text(ticket.pullRequestLabel).underline()) \(Text("↗").font(.caption))")
                    .foregroundStyle(Tidal.blue)
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Pull request \(ticket.pullRequestLabel)")
            .accessibilityHint("Opens GitHub")
        } else {
            Text(ticket.pullRequestLabel).foregroundStyle(Tidal.subtle)
        }
    }
}

/// Why a pull request is or isn't ready, under its ticket's row.
struct StandingLine: View {
    let standing: PullRequestAnswer.Standing

    var body: some View {
        Text(verbatim: standing.line)
            .font(.footnote)
            .foregroundStyle(standing.lineTone.color)
    }
}

/// A finished ticket the snapshot leaves out, whose pull request is ready to merge. It has no page
/// of its own here.
struct ReadyElsewhereRow: View {
    @Environment(\.openURL) private var openURL
    let answer: PullRequestAnswer
    let standing: PullRequestAnswer.Standing

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: answer.plainTitle).foregroundStyle(Tidal.text)
            NeedsYouMark(text: "Needs you")
            if let url = answer.githubURL {
                Button { openURL(url) } label: {
                    Text("\(Text(verbatim: "#\(answer.number) open").underline()) \(Text("↗").font(.caption))")
                        .foregroundStyle(Tidal.blue)
                }
                .font(.subheadline)
                .buttonStyle(.borderless)
                .accessibilityLabel("Pull request #\(answer.number)")
                .accessibilityHint("Opens GitHub")
            } else {
                Text(verbatim: "#\(answer.number) open").font(.subheadline).foregroundStyle(Tidal.subtle)
            }
            StandingLine(standing: standing)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// "1 needs you" in yellow, with a question glyph.
struct NeedsYouMark: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "questionmark.circle")
            .labelStyle(.tight)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Tidal.yellow)
            .lineLimit(1)
            .fixedSize()
    }
}
