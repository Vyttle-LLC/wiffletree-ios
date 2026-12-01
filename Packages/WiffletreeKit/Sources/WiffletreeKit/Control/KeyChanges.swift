import Synchronization

/// What is being changed of each host's Control keys: one setup, recovery or forgetting of a host at
/// a time, and which keys nothing may delete meanwhile. One for the whole app, since two accesses
/// to a host would share its keys.
final class KeyChanges: Sendable {
    static let shared = KeyChanges()

    private struct Host {
        /// The keys there were when the change that runs began. One beyond them is that change's.
        var before: Set<KeyID>?
        /// Keys sent to the host that it has not been heard to have or refuse, so it may take them yet.
        /// Not kept over the app's end, which closes the connection: what that still held the host refuses.
        var unanswered: Set<KeyID> = []
    }

    private let hosts = Mutex<[KeyID: Host]>([:])

    /// Throws `keyChangeRunning` while another runs: a second one that waited would prompt, or
    /// delete a key, long after the person asked for it.
    func begin(for host: KeyID, keys: @Sendable () throws -> [KeyID]) throws {
        try hosts.withLock { hosts in
            guard hosts[host]?.before == nil else { throw ControlError.keyChangeRunning }
            hosts[host, default: Host()].before = Set(try keys())
        }
    }

    func end(for host: KeyID) {
        hosts.withLock { $0[host]?.before = nil }
    }

    /// The key is about to be sent to the host.
    func sends(_ key: KeyID, to host: KeyID) {
        hosts.withLock { _ = $0[host, default: Host()].unanswered.insert(key) }
    }

    /// The host has the key, or never will.
    func settled(_ key: KeyID, for host: KeyID) {
        hosts.withLock { _ = $0[host]?.unanswered.remove(key) }
    }

    /// Those of `keys` that may be deleted: not one a running change made, nor one the host may take yet.
    func deletable(_ keys: [KeyID], of host: KeyID) -> Set<KeyID> {
        hosts.withLock { hosts in
            let state = hosts[host] ?? Host()
            return Set(keys).intersection(state.before ?? Set(keys)).subtracting(state.unanswered)
        }
    }
}
