import Foundation
import WiffletreeKit

/// Face ID for Control for every paired host: one `ControlAccess` each, kept while the host is
/// paired, over every connection and restart. The demo has none.
@MainActor
final class Controls {
    typealias Keyring = ControlKeyring & ControlKeysHere

    private let keyring: any Keyring
    private let records: FileSwitchRecords
    private let memory: RecoveryMemory
    private var hosts: [KeyID: (access: ControlAccess, control: HostControl)] = [:]
    private var watcher: Task<Void, Never>?

    init(keyring: any Keyring = EnclaveControlKeyring(), records: FileSwitchRecords = FileSwitchRecords(), memory: RecoveryMemory = RecoveryMemory()) {
        self.keyring = keyring
        self.records = records
        self.memory = memory
        let changes = records.changes
        watcher = Task { [weak self] in
            for await host in changes { self?.hosts[host]?.control.reloadWarnings() }
        }
    }

    isolated deinit {
        watcher?.cancel()
    }

    /// The access a host's connections are made with.
    func access(to host: PairedHost) -> ControlAccess {
        entry(for: host).access
    }

    /// What the host's screens show of Face ID for Control.
    func control(of host: PairedHost) -> HostControl {
        entry(for: host).control
    }

    /// The host was unpaired on this iPhone: its keys, what was kept of its switch and its warnings go.
    func removed(_ host: KeyID) {
        hosts[host] = nil
        for key in (try? keyring.keys(for: host)) ?? [] { keyring.delete(key, for: host) }
        records.remove(host)
        memory.setKey(nil, of: host)
    }

    private func entry(for host: PairedHost) -> (access: ControlAccess, control: HostControl) {
        if let known = hosts[host.id] { return known }
        let access = ControlAccess(keyring: keyring, records: records)
        let control = HostControl(
            hostID: host.id, hostName: host.name, service: access, keys: keyring, records: records, memory: memory)
        hosts[host.id] = (access, control)
        return (access, control)
    }
}

extension FileSwitchRecords: SwitchWarnings {}

extension EnclaveControlKeyring: ControlKeysHere {
    var hasFaceID: Bool { EnclaveKeyring().hasFaceID }
}
