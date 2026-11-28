import Synchronization

/// The session that drives each shell. Two would each number their typing, and the host would
/// take one's numbers for the other's and drop what it typed.
final class TerminalSessions: Sendable {
    private struct Held {
        weak var session: TerminalSession?
    }

    private let held = Mutex<[String: Held]>([:])

    /// The session that drives a shell over `connection`, or a new one.
    func session(of id: String, on connection: RemoteHostConnection, orNew make: () -> TerminalSession) -> TerminalSession {
        held.withLock { held in
            if let session = held[id]?.session, session.connection === connection, connection.stopped == nil { return session }
            let session = make()
            held[id] = Held(session: session)
            return session
        }
    }

    func add(_ session: TerminalSession) {
        held.withLock { $0[session.id] = Held(session: session) }
    }

    func remove(_ session: TerminalSession) {
        held.withLock { held in
            if held[session.id]?.session === session { held[session.id] = nil }
        }
    }
}
