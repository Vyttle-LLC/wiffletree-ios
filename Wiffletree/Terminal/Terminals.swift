import Foundation
import WiffletreeKit

/// Every paired host's Terminal. It is handed only to the screens that lead to one, never put in
/// the environment, so a file, a web view or a link cannot reach it.
@MainActor
final class Terminals {
    private let keyring: any TerminalKeyring
    private let memory: TerminalMemory
    private let deviceID: () -> KeyID?
    private let makeSurface: (@MainActor () -> any TerminalSurface)?
    private var hosts: [KeyID: (access: TerminalAccess, terminal: HostTerminal)] = [:]
    private var connected: Set<KeyID> = []

    init(
        keyring: any TerminalKeyring = EnclaveKeyring(),
        memory: TerminalMemory = TerminalMemory(),
        deviceID: @escaping () -> KeyID?,
        makeSurface: (@MainActor () -> any TerminalSurface)? = nil
    ) {
        self.keyring = keyring
        self.memory = memory
        self.deviceID = deviceID
        self.makeSurface = makeSurface
    }

    /// The way to a host's terminals, for its connections as they are made.
    func access(to host: PairedHost) -> TerminalAccess {
        if let known = hosts[host.id] { return known.access }
        let access = TerminalAccess()
        let terminal = HostTerminal(
            hostID: host.id, hostName: host.name, host: access, keyring: keyring, memory: memory,
            deviceID: deviceID, makeSurface: makeSurface)
        hosts[host.id] = (access, terminal)
        return access
    }

    /// A host's Terminal, while its Mac offers one to this iPhone. One offered before stays while
    /// the host is off, so a terminal's screen outlasts a dropped connection.
    func terminal(of host: LiveHost) -> HostTerminal? {
        guard let id = host.paired?.id, let terminal = hosts[id]?.terminal else { return nil }
        if host.isConnected { return host.offersTerminal ? terminal : nil }
        return terminal.status == nil ? nil : terminal
    }

    /// Which hosts are connected and offer terminals now. Each that newly does is asked how
    /// Terminal stands, and told of a turning off it missed.
    func connected(to ids: Set<KeyID>) {
        for id in connected.subtracting(ids) { hosts[id]?.terminal.disconnected() }
        for id in ids.subtracting(connected) {
            guard let terminal = hosts[id]?.terminal else { continue }
            Task { await terminal.refresh() }
        }
        connected = ids
    }

    /// A host was removed: its key and its terminal go.
    func removed(_ host: KeyID) {
        hosts.removeValue(forKey: host)?.terminal.removed()
        connected.remove(host)
    }
}

extension LiveHost {
    /// Only a Control device of a Mac that has terminals is offered them.
    var offersTerminal: Bool { !isDemo && level == .control && capabilities.contains("terminal") }
}
