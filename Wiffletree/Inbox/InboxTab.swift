import SwiftUI
import WiffletreeDesignSystem
import WiffletreeKit

/// The host's questions and approvals (mockup 5) and the pull requests only the human can merge
/// (mockup 12): what needs you, and what was decided.
struct InboxTab: View {
    @Environment(LiveHost.self) private var host
    let terminals: Terminals
    @State private var model: InboxModel?

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    InboxScreen(model: model, terminals: terminals)
                } else {
                    Tidal.base
                }
            }
            .navigationTitle("Inbox")
        }
        .onAppear {
            if model?.host !== host { model = InboxModel(host: host) }
        }
        // Pairing the shown Mac again puts a new host in its place.
        .onChange(of: ObjectIdentifier(host)) { model = InboxModel(host: host) }
    }
}

private struct InboxScreen: View {
    enum Section: Hashable { case needsYou, answered }

    @Environment(HumanMerges.self) private var merges
    let model: InboxModel
    let terminals: Terminals
    @State private var section = Section.needsYou
    @State private var isShowingTerminalAccess = false

    var body: some View {
        let terminal = terminals.terminal(of: model.host)
        VStack(spacing: 0) {
            // The list says it is not connected, and since when, over the items it still shows.
            if section == .answered || model.host.snapshot == nil {
                ConnectionBanner(host: model.host)
                    .padding(.bottom, 4)
            }
            Picker("Show", selection: $section) {
                // Before a first snapshot, nobody knows how many.
                Text(model.host.snapshot == nil ? "Needs you" : "Needs you · \(model.open.count + model.terminalNotes.count + model.controlNotes.count + model.host.ready.count)")
                    .tag(Section.needsYou)
                Text("Answered").tag(Section.answered)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.bottom, 4)

            switch section {
            case .needsYou:
                NeedsYouList(
                    model: model, merges: merges,
                    showTerminalAccess: terminal == nil ? nil : { isShowingTerminalAccess = true })
            case .answered: AnsweredList(history: model.history)
            }
        }
        .background(Tidal.base)
        .onChange(of: section, initial: true) { merges.isListChosen = section == .needsYou }
        .navigationDestination(isPresented: $isShowingTerminalAccess) {
            if let terminal { TerminalDevicesView(terminal: terminal) }
        }
    }
}

/// A card per open item, newest first, then the notes about terminals and the pull requests only
/// the human can merge. Only a question swipes to Dismiss.
struct NeedsYouList: View {
    @Environment(\.openChat) private var openChat
    @State private var isShowingLeftOut = false
    let model: InboxModel
    let merges: HumanMerges
    /// Nil where this iPhone can't look at who has Terminal.
    var showTerminalAccess: (() -> Void)?

    var body: some View {
        // Ages grow while the list is open.
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            List {
                if model.host.snapshot != nil, let notice = merges.disconnectedNotice {
                    NoticeBox(systemImage: "wifi.slash", title: notice.title, text: notice.text, retry: model.host.tryAgain)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                if model.host.level == .viewOnly {
                    Text(model.host.level.explanation)
                        .font(.footnote)
                        .foregroundStyle(Tidal.subtle)
                        .fixedSize(horizontal: false, vertical: true)
                        .listRowBackground(Color.clear)
                }
                ForEach(model.open) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        InboxCard(item: item, model: model)
                        if !model.host.isConnected, let asOf = merges.asOf {
                            Text(model.host.level == .control ? "As of \(asOf). Connect to answer." : "As of \(asOf).")
                                .font(.footnote)
                                .foregroundStyle(Tidal.subtle)
                                .padding(.horizontal, 4)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        if item.canDismiss && model.canAnswer {
                            Button(item.handCheck == nil ? "Dismiss" : "Dismiss unanswered", systemImage: "xmark") {
                                Task { await model.dismiss(item) }
                            }
                            .tint(Tidal.subtle)
                        }
                    }
                }
                // Above the pull requests, so that no long list of them hides a red one.
                if !model.terminalNotes.isEmpty {
                    TerminalNotesSection(notes: model.terminalNotes, hostName: model.host.name, showAccess: showTerminalAccess)
                }
                if !model.controlNotes.isEmpty {
                    ControlNotesSection(notes: model.controlNotes, hostName: model.host.name)
                }
                HumanMergeRows(
                    list: merges.list, ask: { if merges.ask(about: $0) { openChat($0.projectID) } },
                    openedText: merges.openedText, opened: merges.noteOpened,
                    showLeftOut: { isShowingLeftOut = true })
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 1)
            .scrollContentBackground(.hidden)
        }
        .sheet(isPresented: $isShowingLeftOut) { LeftOutSheet(sections: merges.list.leftOut) }
    }
}

extension LiveHost {
    /// Tries the connection again now, keeping what is shown unless it has stopped for good.
    fileprivate func tryAgain() {
        switch state {
        case .failed, .closed: restart()
        case .connecting, .connected, .waiting: connection.reconnectNow()
        }
    }
}
