import Foundation
import Synchronization

/// The device's Control keys, one host apart from another, and the prompt to sign with one.
public protocol ControlKeyring: Sendable {
    /// Whether the app is active, so a prompt would be seen.
    var isAppActive: Bool { get async }
    /// The keys kept for a host, the oldest first: two during a replacement.
    func keys(for host: KeyID) throws -> [KeyID]
    /// Makes a new key, tries it, and keeps it beside those before: its public key, SEC1
    /// uncompressed, 65 bytes. Never one made before.
    func make(for host: KeyID) async throws -> Data
    /// Prompts, and signs with ECDSA P-256 and SHA-256: raw `r ‖ s`, 64 bytes. Throws when the
    /// person cancels.
    func sign(_ message: Data, with key: KeyID, for host: KeyID) async throws -> Data
    func delete(_ key: KeyID, for host: KeyID)
}

/// One tap, which may prompt once. Make it where the person tapped, and pass it to every request
/// that tap leads to.
public final class ControlTap: Sendable {
    private let prompted = Latch()

    public init() {}

    /// True only the first time.
    func prompts() -> Bool { prompted.set() }
}

/// Face ID for Control on one host. Give it to the host's connections as they are made: without it
/// they say nothing of Face ID, and never prompt. The resume token is here, in memory only.
public final class ControlAccess: Sendable {
    private struct Shared {
        weak var connection: RemoteHostConnection?
        var token: Token?
        /// The prompt in progress on a connection.
        var proofs: [ObjectIdentifier: Task<Void, any Error>] = [:]
    }

    private struct Token {
        let id = UUID()
        let bytes: TerminalBytes
        let hostID: KeyID
        let deviceID: KeyID
        /// The connection that was checked.
        let checked: ObjectIdentifier
        /// When the check it continues has certainly ended.
        var until: ContinuousClock.Instant
    }

    private let keyring: any ControlKeyring
    private let records: any SwitchRecordStore
    private let now: @Sendable () -> Date
    private let elapsed: @Sendable () -> ContinuousClock.Instant
    private let shared = Mutex(Shared())
    /// When the latest answer compared with a record was asked for. Held while one is compared, so
    /// answers are, one at a time.
    private let compared = Mutex<ContinuousClock.Instant?>(nil)

    public convenience init(keyring: any ControlKeyring, records: any SwitchRecordStore) {
        self.init(keyring: keyring, records: records, now: { Date() }, elapsed: { .now })
    }

    init(
        keyring: any ControlKeyring, records: any SwitchRecordStore,
        now: @escaping @Sendable () -> Date, elapsed: @escaping @Sendable () -> ContinuousClock.Instant
    ) {
        self.keyring = keyring
        self.records = records
        self.now = now
        self.elapsed = elapsed
    }

    func run(over connection: RemoteHostConnection) {
        shared.withLock { $0.connection = connection }
    }

    // MARK: - What the host says

    /// What the host says now. It is compared with what is kept of the host's switch, and the keys
    /// that the one in force replaced are deleted.
    public func status() async throws -> ControlAnswer {
        let session = try await link()
        guard session.offersControlCheck else {
            compare(nil, of: session)
            throw ConnectionError.controlNotOffered
        }
        return try await status(on: session)
    }

    private func status(on session: HostSession) async throws(ConnectionError) -> ControlAnswer {
        let answer = try await askStatus(session)
        deleteReplacedKeys(answer.status, for: session.hostID)
        return answer
    }

    private func askStatus(_ session: HostSession) async throws(ConnectionError) -> ControlAnswer {
        let asked = elapsed()
        let answer = ControlAnswer(status: try await session.controlRequest(ControlStatusCommand()), askedAt: asked)
        compare(answer, of: session)
        return answer
    }

    /// Compares an answer with what is kept, and keeps it. An answer asked for before the one last
    /// compared says nothing newer.
    private func compare(_ answer: ControlAnswer?, of session: HostSession) {
        compared.withLock { compared in
            if let answer, let compared, answer.askedAt < compared { return }
            let kept: SwitchRecord?
            do {
                kept = try records.record(of: session.hostID)
            } catch {
                // Unreadable is not the first answer: nothing is compared, and nothing kept is lost.
                return
            }
            let at = Int64(now().timeIntervalSince1970 * 1000)
            let judged = SwitchRecord.judged(
                kept, answer: answer?.status, level: session.level, offersCheck: session.offersControlCheck, at: at)
            if let record = judged.kept, record != kept { try? records.save(record, raising: judged.warnings, of: session.hostID) }
            if let answer { compared = answer.askedAt }
        }
    }

    // MARK: - A new connection

    /// Continues a check on a new connection, before anything else is sent on it. Refused, the
    /// token goes and nothing is shown.
    func resume(on session: HostSession) async throws(ConnectionError) {
        let asked = elapsed()
        let token = shared.withLock { shared in
            if let until = shared.token?.until, until <= asked { shared.token = nil }
            return shared.token
        }
        guard session.offersControlCheck, let token,
              token.hostID == session.hostID, token.deviceID == session.deviceID else { return }
        do throws(ConnectionError) {
            let reply = try await session.controlRequest(ControlResumeCommand(resumeToken: token.bytes), within: handshakeStepLimit)
            shared.withLock { shared in
                guard shared.token?.id == token.id else { return }
                switch reply {
                case .checked(_, let endsIn): shared.token?.until = min(token.until, asked + endsIn)
                case .faceIDNeeded: shared.token = nil
                }
            }
        } catch {
            // A connection that only refused this one is still good for everything else.
            switch error {
            case .commandFailed, .refused, .unexpectedMessage: return
            default: throw error
            }
        }
    }

    /// A new connection is ready: notes whether it offers the check, and asks for its status.
    func arrived(on session: HostSession) {
        compare(nil, of: session)
        guard session.offersControlCheck else { return }
        Task { _ = try? await self.status(on: session) }
    }

    // MARK: - The check

    /// Sends a change once, and once more if the host refused it for want of a check and `tap` may
    /// prompt for one. Refused, it had done nothing. A lost reply is no refusal, and nothing is
    /// sent again after one.
    func change<Reply: Sendable>(
        on session: HostSession, from tap: ControlTap, _ send: @Sendable () async throws(ConnectionError) -> Reply
    ) async throws -> Reply {
        let token = shared.withLock { $0.token?.id }
        do {
            return try await send()
        } catch {
            guard case .refused(_, .faceIDNeeded) = error else { throw error }
            try await prove(on: session, for: tap, refused: error, unlessCheckedSince: token)
            return try await send()
        }
    }

    /// Checks the connection, joining a prompt already shown for it. One checked since the change
    /// was first sent needs no prompt.
    private func prove(
        on session: HostSession, for tap: ControlTap, refused: ConnectionError, unlessCheckedSince before: UUID?
    ) async throws {
        let id = ObjectIdentifier(session)
        let proof = shared.withLock { shared -> Task<Void, any Error>? in
            if let token = shared.token, token.checked == id, token.id != before { return nil }
            if let proof = shared.proofs[id] { return proof }
            let proof = Task {
                defer { self.shared.withLock { $0.proofs[id] = nil } }
                try await self.prompt(on: session, for: tap, refused: refused)
            }
            shared.proofs[id] = proof
            return proof
        }
        try await proof?.value
    }

    private func prompt(on session: HostSession, for tap: ControlTap, refused: ConnectionError) async throws {
        do {
            // Two keys are kept during a replacement, and only one is in force.
            guard let key = try await status(on: session).status.keyID, try keyring.keys(for: session.hostID).contains(key) else {
                throw ControlError.keyNotHere
            }
            let nonce = try await session.controlRequest(ControlNonceCommand()).nonce
            guard await keyring.isAppActive, tap.prompts() else { throw refused }
            let message = ControlSignature.message(nonce: nonce.data, hostID: session.hostID, deviceID: session.deviceID)
            let signature = try await keyring.sign(message, with: key, for: session.hostID)
            let asked = elapsed()
            let reply = try await session.controlRequest(ControlCheckCommand(nonce: nonce, signature: TerminalBytes(signature)))
            guard case .checked(let token, let endsIn) = reply else { throw refused }
            shared.withLock { shared in
                shared.token = Token(
                    bytes: token, hostID: session.hostID, deviceID: session.deviceID, checked: ObjectIdentifier(session),
                    until: asked + endsIn)
            }
        } catch let error as ConnectionError where error.mayHaveArrived {
            // Of these only the check may have arrived. The change was refused, and did nothing.
            throw error.isLost ? ConnectionError.notConnected : refused
        }
    }

    // MARK: - Setting up and recovery

    /// Asks the human at the host to let this device use Control with a new key, proving the scan
    /// of the code the host shows. A code for another host or device throws, and nothing is made
    /// or sent. The keys before stay until the host says that the new one is in force.
    ///
    /// - Parameter scanned: The text of the QR code as the camera read it, never pasted or typed.
    public func setUp(scanned: String) async throws -> ControlSetup {
        let code = try ControlSetupCode(scanned: scanned)
        let session = try await offeringLink()
        try code.check(hostID: session.hostID, deviceID: session.deviceID)
        let publicKey = try await keyring.make(for: session.hostID)
        let key = KeyID(publicKey: publicKey)
        let command = ControlEnrollCommand(publicKey: TerminalBytes(publicKey), proof: TerminalBytes(code.proof(publicKey: publicKey)))
        do throws(ConnectionError) {
            switch try await session.controlRequest(command) {
            case .waiting:
                return ControlSetup(keyID: key, codeWasUsed: false)
            case .alreadyUsed:
                keyring.delete(key, for: session.hostID)
                return ControlSetup(keyID: key, codeWasUsed: true)
            }
        } catch {
            // After a lost reply the human may allow it yet.
            if error.refusal != nil { keyring.delete(key, for: session.hostID) }
            throw error
        }
    }

    /// Replaces the key in force with a new one, with the recovery code a person typed. What is
    /// not a code throws, and nothing is made or sent.
    public func recover(typed: String) async throws -> ControlRecovery {
        let code = try ControlRecoveryCode(typed: typed)
        let session = try await offeringLink()
        let publicKey = try await keyring.make(for: session.hostID)
        let key = KeyID(publicKey: publicKey)
        var refusal: String?
        do throws(ConnectionError) {
            _ = try await session.controlRequest(ControlRecoverCommand(code: code.bytes, publicKey: TerminalBytes(publicKey)))
        } catch {
            refusal = error.refusal
        }
        // Whatever it answered, only what it then has says whether the code is spent.
        guard let inForce = try? await status().status.keyID else {
            return refusal.map(ControlRecovery.refused) ?? .unconfirmed(key)
        }
        if inForce == key {
            shared.withLock { $0.token = nil }
            return .recovered(key)
        }
        guard let refusal else { return .unconfirmed(key) }
        keyring.delete(key, for: session.hostID)
        return .refused(refusal)
    }

    /// Forgets this device's key at the host, and once it has, all that are here.
    public func forget(from tap: ControlTap) async throws {
        let session = try await offeringLink()
        _ = try await change(on: session, from: tap) { () async throws(ConnectionError) in
            try await session.controlRequest(ControlForgetCommand())
        }
        shared.withLock { $0.token = nil }
        for key in try keyring.keys(for: session.hostID) { keyring.delete(key, for: session.hostID) }
    }

    /// Deletes the keys made before the one in force. One that waits at the host, or was made
    /// after it, may yet be allowed.
    private func deleteReplacedKeys(_ status: ControlStatus, for host: KeyID) {
        guard let key = status.keyID, let keys = try? keyring.keys(for: host), let index = keys.firstIndex(of: key) else { return }
        for replaced in keys[..<index] where replaced != status.pendingKeyID { keyring.delete(replaced, for: host) }
    }

    private func link() async throws -> HostSession {
        guard let connection = shared.withLock({ $0.connection }) else { throw ConnectionError.notConnected }
        return try await connection.controlLink()
    }

    private func offeringLink() async throws -> HostSession {
        let session = try await link()
        guard session.offersControlCheck else { throw ConnectionError.controlNotOffered }
        return session
    }
}

extension ConnectionError {
    /// The host's words when it refused a command, which then did nothing.
    var refusal: String? {
        switch self {
        case .commandFailed(let words), .refused(let words, _): words
        default: nil
        }
    }
}
