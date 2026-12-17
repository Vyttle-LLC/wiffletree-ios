import Synchronization

/// What is being changed of each host's Control keys: one setup, recovery or forgetting of a host at
/// a time, and which keys nothing may delete meanwhile. One for the whole app, since two accesses
/// to a host would share its keys. It never calls the keyring, which may not answer.
final class KeyChanges: Sendable {
    static let shared = KeyChanges()

    private struct Host {
        /// The keys there were when the change that runs began. One beyond them is that change's.
        var before: Set<KeyID>?
        /// Keys sent to the host that it has not been heard to have or refuse, so it may take them yet.
        /// Not kept over the app's end, which closes the connection: what that still held the host refuses.
        var unanswered: Set<KeyID> = []
        /// Keys to delete once the host says that it has none, after a forgetting it did not confirm.
        var forgetting: Set<KeyID> = []
        /// Keys sent with a recovery code whose outcome was never told to the person.
        var recovering: Set<KeyID> = []
    }

    private let hosts = Mutex<[KeyID: Host]>([:])

    /// Takes the host's turn, its keys being `keys`. Throws `keyChangeRunning` while another change
    /// runs: a second one that waited would prompt, or delete a key, long after the person asked for it.
    func begin(for host: KeyID, keys: [KeyID]) throws {
        try hosts.withLock { hosts in
            guard hosts[host]?.before == nil else { throw ControlError.keyChangeRunning }
            hosts[host, default: Host()].before = Set(keys)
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

    /// A forgetting was sent, and may have been done.
    func forgets(_ keys: Set<KeyID>, of host: KeyID) {
        hosts.withLock { $0[host, default: Host()].forgetting.formUnion(keys) }
    }

    /// A check with the key passed, so a forgetting of it that was not confirmed was not done. A
    /// later status without it, such as after a Forget at the host that was not saved, must not
    /// delete it: the host would count it again once it restarts.
    func checked(with key: KeyID, of host: KeyID) {
        hosts.withLock { _ = $0[host]?.forgetting.remove(key) }
    }

    /// Those of `keys` that a forgetting left to delete, once a status says that the host has none.
    func takeForgetting(_ keys: Set<KeyID>, of host: KeyID) -> Set<KeyID> {
        hosts.withLock { hosts in
            let taken = hosts[host]?.forgetting.intersection(keys) ?? []
            hosts[host]?.forgetting.subtract(taken)
            return taken
        }
    }

    /// The key is about to be sent with a recovery code.
    func recovers(with key: KeyID, of host: KeyID) {
        hosts.withLock { _ = $0[host, default: Host()].recovering.insert(key) }
    }

    func isRecovering(with key: KeyID, of host: KeyID) -> Bool {
        hosts.withLock { $0[host]?.recovering.contains(key) ?? false }
    }

    /// The person was told, or the host has made another code since.
    func recoveryIsOver(with key: KeyID, of host: KeyID) {
        hosts.withLock { _ = $0[host]?.recovering.remove(key) }
    }
}
