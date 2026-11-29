import SwiftUI
import WiffletreeDesignSystem
import WiffletreeKit

/// A host's settings: whether Terminal is set up on this iPhone, and the other devices'.
struct TerminalSection: View {
    @Environment(\.scenePhase) private var scenePhase
    let terminal: HostTerminal
    var host: LiveHost?
    @State private var isOnScreen = false
    @State private var isSettingUp = false
    @State private var isTurningOff = false
    @State private var opened: TerminalScreenModel?

    /// The setup as it may be drawn. Off the screen the words Allow relies on go, because SwiftUI
    /// shows its last drawing first when the screen comes back.
    private var state: HostTerminal.Setup {
        let setup = terminal.setup
        guard setup == .waiting(hasOurKey: true), !isOnScreen || scenePhase != .active else { return setup }
        return .unknown
    }

    var body: some View {
        let state = state
        Section {
            // On the row that is always here, so nothing presented goes with another row.
            TerminalSetupRow(state: state, hostName: terminal.hostName, hasFaceID: terminal.hasFaceID)
                .background {
                    if terminal.setup == .waiting(hasOurKey: true) {
                        Color.clear.privacyCover("Terminal on \(terminal.hostName)")
                    }
                }
                .onAppear {
                    terminal.timePassed()
                    isOnScreen = true
                }
                .onDisappear { isOnScreen = false }
                .task {
                    // The human may be answering on the host right now.
                    while !Task.isCancelled {
                        await terminal.refresh()
                        terminal.timePassed()
                        try? await Task.sleep(for: .seconds(2))
                    }
                }
                .task {
                    // Apart from the asking, which may hang: words the host no longer stands
                    // behind go all the same.
                    while !Task.isCancelled {
                        terminal.timePassed()
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                }
                .onChange(of: scenePhase) { terminal.timePassed() }
                .sheet(isPresented: $isSettingUp) { TerminalSetupView(terminal: terminal) }
                .terminalScreen($opened, of: terminal, on: host)
                .confirmationDialog("Turn off Terminal on this iPhone?", isPresented: $isTurningOff, titleVisibility: .visible) {
                    Button("Turn off", role: .destructive) { Task { await terminal.turnOff() } }
                } message: {
                    Text("This deletes the Face ID key and ends any terminal this iPhone has open. A program that detached itself or ran under sudo may still be running.")
                }
            switch state {
            case .unknown:
                EmptyView()
            case .off, .offUntold:
                if terminal.hasFaceID { setUp("Set up Terminal…") }
            case .keyLost, .keyGone:
                setUp("Set up Terminal…")
                turnOff("Turn off on this iPhone")
            case .waiting, .alreadyUsed:
                setUp("Scan a new code…")
                turnOff("Cancel on this iPhone")
            case .on:
                if terminal.canOpen {
                    Button { opened = terminal.openScreen() } label: {
                        HStack {
                            Text("Open Terminal")
                            Spacer()
                            Image(systemName: "faceid")
                        }
                    }
                }
                turnOff("Turn off on this iPhone")
            }
        } header: {
            Text("Terminal")
        } footer: {
            footer(state)
        }

        Section {
            NavigationLink("Terminal access") { TerminalDevicesView(terminal: terminal) }
        } footer: {
            Text("See which devices have a terminal open, and stop one or turn it off.")
        }
    }

    private func setUp(_ title: String) -> some View {
        Button(title) { isSettingUp = true }
    }

    private func turnOff(_ title: String) -> some View {
        Button(title, role: .destructive) { isTurningOff = true }
    }

    @ViewBuilder private func footer(_ state: HostTerminal.Setup) -> some View {
        switch state {
        case .unknown, .off:
            Text("Run a shell on \(terminal.hostName) from this iPhone, for jobs like logging in to a tool. It needs \(terminal.hasFaceID ? "Face ID" : "an iPhone with Face ID, which this one doesn’t have"), and works only from networks you chose on \(terminal.hostName).")
        case .offUntold:
            Text("Terminal was turned off or its setup cancelled on this iPhone, and the key is not kept. \(terminal.hostName) is told when it is next connected. If it still shows a request, choose Decline there.")
        case .waiting(hasOurKey: true):
            Text("If this says “This code was already used” instead, choose Decline on \(terminal.hostName). Nothing is on until you click Allow there.")
        case .waiting(hasOurKey: false):
            Text("This iPhone can’t tell whether the request on \(terminal.hostName) is its own. Choose Decline there, then scan a new code.")
        case .alreadyUsed:
            Text("Another device used the code first. Choose Decline on \(terminal.hostName), then show a new code and scan it.")
        case .on:
            Text("Turning it off deletes the Face ID key. Adding a face in iOS also makes it unusable, and you set Terminal up again.")
        case .keyLost:
            Text("The faces enrolled in iOS changed, so the Face ID key can’t be used any more. Set Terminal up again with a new code from \(terminal.hostName).")
        case .keyGone:
            Text("This iPhone no longer has its Face ID key. iOS deletes it when the passcode is removed. Terminal is still on for this iPhone on \(terminal.hostName): turn it off here, or set it up again.")
        }
    }
}

struct TerminalSetupRow: View {
    let state: HostTerminal.Setup
    let hostName: String
    var hasFaceID = true

    var body: some View {
        HStack(spacing: 12) {
            TerminalTile()
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(Tidal.subtle) }
            }
            Spacer(minLength: 0)
            mark
        }
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        switch state {
        case .unknown, .off, .offUntold, .on, .keyLost, .keyGone: "Terminal"
        case .waiting(hasOurKey: true): "\(hostName) has this iPhone’s key"
        case .waiting(hasOurKey: false): "A request waits on \(hostName)"
        case .alreadyUsed: "This code was already used"
        }
    }

    private var detail: String? {
        switch state {
        case .unknown: "Checking…"
        case .off: hasFaceID ? "Off" : "Needs an iPhone with Face ID"
        case .offUntold: "Off here · \(hostName) hasn’t been told yet"
        case .waiting(hasOurKey: true): "Click Allow on \(hostName)’s card"
        case .waiting(hasOurKey: false), .alreadyUsed: "Choose Decline on \(hostName)"
        case .on(let id): "On · key \(id.hex.prefix(4))·\(id.hex.dropFirst(4).prefix(4))…"
        case .keyLost: "Face ID changed. Set it up again"
        case .keyGone: "The Face ID key is gone"
        }
    }

    @ViewBuilder private var mark: some View {
        switch state {
        case .unknown, .off: EmptyView()
        case .offUntold: StatusLabel("", systemImage: "clock", tone: .yellow).accessibilityLabel("Not told yet")
        case .waiting(hasOurKey: true): StatusLabel("", systemImage: "clock", tone: .yellow).accessibilityLabel("Waiting")
        case .waiting(hasOurKey: false), .alreadyUsed, .keyLost, .keyGone:
            StatusLabel("", systemImage: "exclamationmark.triangle", tone: .red).accessibilityLabel("Warning")
        case .on: StatusLabel("On", systemImage: "checkmark", tone: .green)
        }
    }
}
