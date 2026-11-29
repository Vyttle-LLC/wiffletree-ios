import SwiftUI
import WiffletreeDesignSystem
import WiffletreeKit

/// Every device's Terminal on a host, to stop one or turn it off: never to open or allow one.
struct TerminalDevicesView: View {
    let terminal: HostTerminal
    @State private var devices: [TerminalDevice] = []
    @State private var own: TerminalDevice?
    @State private var isLoaded = false
    @State private var error: String?
    @State private var turningOff: TerminalDevice?

    var body: some View {
        TidalList {
            if let error {
                Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Tidal.red) }
            }
            if !isLoaded, error == nil { Section { ProgressView() } }
            ForEach(devices, id: \.deviceID.hex) { device in
                Section {
                    TerminalDeviceRows(device: device) { session in
                        act { try await terminal.stop(session, of: device) }
                    } turnOff: {
                        turningOff = device
                    }
                } header: {
                    Text(verbatim: device.name)
                } footer: {
                    if device.enabled {
                        Text("It can’t be turned back on from here. \(device.name) has to ask again, and you allow it on \(terminal.hostName). Stopping or turning off ends the shell; a program that detached itself or ran under sudo may go on.")
                    }
                }
            }
            if let own {
                Section("This iPhone") {
                    LabeledContent("Terminal", value: own.enabled ? "On" : "Not set up")
                }
            }
        }
        .navigationTitle("Terminal access")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .confirmationDialog(
            "Turn off Terminal for \(turningOff?.name ?? "this device")?",
            isPresented: Binding(get: { turningOff != nil }, set: { if !$0 { turningOff = nil } }),
            titleVisibility: .visible,
            presenting: turningOff
        ) { device in
            Button("Turn off", role: .destructive) {
                act { try await terminal.turnOff(device) }
            }
        } message: { device in
            Text("This ends its terminals. It doesn’t remove \(device.name)’s Control: do that on \(terminal.hostName).")
        }
    }

    private func load() async {
        do {
            let found = try await terminal.devices()
            (devices, own) = (found.others, found.own)
            isLoaded = true
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func act(_ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
                await load()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct TerminalDeviceRows: View {
    let device: TerminalDevice
    let stop: (TerminalSummary) -> Void
    let turnOff: () -> Void

    var body: some View {
        ForEach(device.sessions, id: \.terminalID) { session in
            HStack(spacing: 12) {
                TerminalTile()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Open since \(session.opened.formatted(date: .omitted, time: .shortened))")
                    Text(session.attached ? "Connected" : "Away").font(.subheadline).foregroundStyle(Tidal.subtle)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                Button("Stop", role: .destructive) { stop(session) }
                    .buttonStyle(.borderless)
                    .tint(Tidal.red)
                    .accessibilityLabel("Stop the terminal of \(device.name)")
            }
        }
        if device.enabled {
            if device.sessions.isEmpty { LabeledContent("Terminal", value: "On") }
            Button("Turn off Terminal for \(device.name)", role: .destructive, action: turnOff)
                .tint(Tidal.red)
        } else {
            LabeledContent("Terminal", value: "Not set up")
        }
    }
}

extension TerminalSummary {
    var opened: Date { Date(timeIntervalSince1970: Double(openedAt) / 1000) }

    /// How long it has been away and has left, in words; nil while a connection is attached.
    func away(at now: Date) -> String? {
        guard !attached, let endsAt else { return nil }
        let left = max(0, Int((Double(endsAt) / 1000 - now.timeIntervalSince1970) / 60 + 0.5))
        return "Away \(max(0, TerminalWords.awayMinutes - left)) min · ends in \(left) min if you don’t return"
    }
}
