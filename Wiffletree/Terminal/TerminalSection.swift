import SwiftUI
import WiffletreeDesignSystem
import WiffletreeKit

/// A host's settings: whether Terminal is set up on this iPhone, and the other devices'.
struct TerminalSection: View {
    @Environment(\.scenePhase) private var scenePhase
    let terminal: HostTerminal
    @State private var isSettingUp = false
    @State private var isTurningOff = false
    @State private var opened: TerminalScreenModel?

    var body: some View {
        let state = terminal.setup
        Section {
            // On the row that is always here, so nothing presented goes with another row.
            TerminalSetupRow(state: state, hostName: terminal.hostName)
                .task {
                    // The human may be answering on the host right now.
                    while !Task.isCancelled {
                        await terminal.refresh()
                        try? await Task.sleep(for: .seconds(2))
                    }
                }
                .task {
                    // Apart from the asking, which may hang: words the host no longer stands
                    // behind go all the same.
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(500))
                        terminal.timePassed()
                    }
                }
                .onChange(of: scenePhase) { terminal.timePassed() }
                .sheet(isPresented: $isSettingUp) { TerminalSetupView(terminal: terminal) }
                .terminalScreen($opened, of: terminal)
            switch state {
            case .unknown:
                EmptyView()
            case .off, .keyLost:
                Button("Set up Terminal…") { isSettingUp = true }
            case .waiting, .alreadyUsed:
                Button("Scan a new code…") { isSettingUp = true }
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

    private func turnOff(_ title: String) -> some View {
        Button(title, role: .destructive) { isTurningOff = true }
            .confirmationDialog("Turn off Terminal on this iPhone?", isPresented: $isTurningOff, titleVisibility: .visible) {
                Button("Turn off", role: .destructive) { Task { await terminal.turnOff() } }
            } message: {
                Text("This deletes the Face ID key and ends any terminal this iPhone has open. A program that detached itself or ran under sudo may still be running.")
            }
    }

    @ViewBuilder private func footer(_ state: HostTerminal.Setup) -> some View {
        switch state {
        case .unknown, .off:
            Text("Run a shell on \(terminal.hostName) from this iPhone, for jobs like logging in to a tool. It needs Face ID, and works only from networks you chose on \(terminal.hostName).")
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
        }
    }
}

struct TerminalSetupRow: View {
    let state: HostTerminal.Setup
    let hostName: String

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
        case .unknown, .off, .on, .keyLost: "Terminal"
        case .waiting(hasOurKey: true): "\(hostName) has this iPhone’s key"
        case .waiting(hasOurKey: false): "A request waits on \(hostName)"
        case .alreadyUsed: "This code was already used"
        }
    }

    private var detail: String? {
        switch state {
        case .unknown: "Checking…"
        case .off: "Off"
        case .waiting(hasOurKey: true): "Click Allow on \(hostName)’s card"
        case .waiting(hasOurKey: false), .alreadyUsed: "Choose Decline on \(hostName)"
        case .on(let id): "On · key \(id.hex.prefix(4))·\(id.hex.dropFirst(4).prefix(4))…"
        case .keyLost: "Face ID changed. Set it up again"
        }
    }

    @ViewBuilder private var mark: some View {
        switch state {
        case .unknown, .off: EmptyView()
        case .waiting(hasOurKey: true): StatusLabel("", systemImage: "clock", tone: .yellow).accessibilityLabel("Waiting")
        case .waiting(hasOurKey: false), .alreadyUsed, .keyLost:
            StatusLabel("", systemImage: "exclamationmark.triangle", tone: .red).accessibilityLabel("Warning")
        case .on: StatusLabel("On", systemImage: "checkmark", tone: .green)
        }
    }
}
