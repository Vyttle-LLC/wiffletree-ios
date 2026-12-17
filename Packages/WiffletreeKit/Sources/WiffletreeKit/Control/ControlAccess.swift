import Foundation
import Synchronization

/// The device's Control keys, one host apart from another, and the prompt to sign with one.
///
/// `make`, `sign` and `keys` must end when their Task is cancelled, the prompt with them: until
/// `make` or `sign` ends, no other prompt shows, and until `make` ends, the host's keys can't be
/// changed otherwise.
public protocol ControlKeyring: Sendable {
    /// Whether the app is active, so a prompt would be seen.
    var isAppActive: Bool { get async }
    /// The keys kept for a host, the oldest first: two during a replacement.
    func keys(for host: KeyID) throws -> [KeyID]
    /// Makes a new key, tries it, and keeps it beside those before: its public key, SEC1
    /// uncompressed, 65 bytes. Never one made before.
    func make(for host: KeyID) async throws -> Data
    /// Prompts with `reason`, and signs with ECDSA P-256 and SHA-256: raw `r ‖ s`, 64 bytes.
    /// Throws when the person cancels.
    func sign(_ message: Data, with key: KeyID, for host: KeyID, reason: String) async throws -> Data
    func delete(_ key: KeyID, for host: KeyID)
}

/// One tap, which may prompt once. Make it where the person tapped, and pass it to every request
/// that tap leads to.
public final class ControlTap: Sendable {
    private let prompted = Latch()
    /// What Face ID's prompt says it is for, such as "Face ID to send to Tide alerts".
    public let reason: String

    public init(reason: String = "Face ID for Control") {
        self.reason = reason
        isWithoutPrompt = false
    }

    private init(withoutPrompt: Void) {
        reason = ""
        isWithoutPrompt = true
        prompted.set()
    }

    /// For what the app sends again by itself, with no one tapping: it never prompts, so a change
    /// that needs a check stays refused.
    public static func withoutPrompt() -> ControlTap { ControlTap(withoutPrompt: ()) }

    /// Whether it was made never to prompt.
    public let isWithoutPrompt: Bool

    /// True only the first time.
    func prompts() -> Bool { prompted.set() }
}

/// Face ID for Control on one host. Give it to the host's connections as they are made: without it
/// they say nothing of Face ID, and never prompt. The resume token is here, in memory only.
public final class ControlAccess: Sendable {
    private struct Shared {
        weak var connection: RemoteHostConnection?
        var token: Token?
        /// The proof in progress on a connection.
        var proofs: [ObjectIdentifier: Proof] = [:]
    }

    private struct Proof {
        enum Outcome {
            case checked
            /// The tap it was for had prompted before, so it asked no one.
            case tapSpent
        }

        let id = UUID()
        let task: Task<Outcome, any Error>
        /// The changes that wait for it. With none left it is cancelled.
        var waiting = 1
    }

    private struct Token {
        let id = UUID()
        let bytes: TerminalBytes
        let hostID: KeyID
        let deviceID: KeyID
        /// The key the check was signed with.
        let key: KeyID
        /// The connection that was checked.
        let checked: ObjectIdentifier
        /// When it is let go: counted from when the check was sent, so no later than the host's own
        /// deadline, and up to a round trip before it.
        var until: ContinuousClock.Instant
    }

    private let keyring: any ControlKeyring
    private let records: any SwitchRecordStore
    private let now: @Sendable () -> Date
    private let elapsed: @Sendable () -> ContinuousClock.Instant
    private let sleep: @Sendable (ContinuousClock.Instant) async -> Void
    /// How long a host may take to answer a command of Face ID.
    private let limit: Duration
    private let changes: KeyChanges
    private let prompts: PromptTurn
    private let shared = Mutex(Shared())
    /// When the latest answer compared with a record was asked for. Held while one is compared, so
    /// answers are, one at a time.
    private let compared = Mutex<ContinuousClock.Instant?>(nil)

    public convenience init(keyring: any ControlKeyring, records: any SwitchRecordStore) {
        self.init(keyring: keyring, records: records, now: { Date() }, elapsed: { .now })
    }

    init(
        keyring: any ControlKeyring, records: any SwitchRecordStore,
        now: @escaping @Sendable () -> Date, elapsed: @escaping @Sendable () -> ContinuousClock.Instant,
        sleep: @escaping @Sendable (ContinuousClock.Instant) async -> Void = { try? await Task.sleep(until: $0, clock: .continuous) },
        limit: Duration = handshakeStepLimit, changes: KeyChanges = .shared, prompts: PromptTurn = .shared
    ) {
        self.keyring = keyring
        self.records = records
        self.now = now
        self.elapsed = elapsed
        self.sleep = sleep
        self.limit = limit
        self.changes = changes
        self.prompts = prompts
    }

    func run(over connection: RemoteHostConnection) {
        shared.withLock { $0.connection = connection }
    }

    /// Whether a resume token is held.
    var holdsToken: Bool { shared.withLock { $0.token != nil } }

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
        let host = session.hostID
        // What a deletion may take is settled before the request goes: a key made after it is none of its business.
        let deletable = changes.deletable((try? keyring.keys(for: host)) ?? [], of: host)
        let answer = try await askStatus(session)
        deleteReplacedKeys(answer.status, among: deletable, for: host)
        finishForgetting(answer.status, among: deletable, for: host)
        if answer.status.codeMade, let key = answer.status.keyID { changes.recoveryIsOver(with: key, of: host) }
        for key in [answer.status.keyID, answer.status.pendingKeyID].compactMap(\.self) { changes.settled(key, for: host) }
        return answer
    }

    private func askStatus(_ session: HostSession) async throws(ConnectionError) -> ControlAnswer {
        let asked = elapsed()
        let answer = ControlAnswer(status: try await session.controlRequest(ControlStatusCommand(), within: limit), askedAt: asked)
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

    /// Continues a check on a new connection, before anything else is sent on it.
    /// `face_id_needed` drops the token, any other refusal keeps it, and nothing is shown.
    func resume(on session: HostSession) async throws(ConnectionError) {
        let asked = elapsed()
        let token = shared.withLock { shared in
            if let until = shared.token?.until, until <= asked { shared.token = nil }
            return shared.token
        }
        guard session.offersControlCheck, let token,
              token.hostID == session.hostID, token.deviceID == session.deviceID else { return }
        do throws(ConnectionError) {
            let reply = try await session.controlRequest(ControlResumeCommand(resumeToken: token.bytes), within: limit)
            let until = shared.withLock { shared -> ContinuousClock.Instant? in
                guard shared.token?.id == token.id else { return nil }
                switch reply {
                case .checked(_, let endsIn):
                    // The same key is still in force, so a forgetting of it that was not confirmed was not done.
                    changes.checked(with: token.key, of: token.hostID)
                    shared.token?.until = min(token.until, asked + endsIn)
                case .faceIDNeeded: shared.token = nil
                }
                return shared.token?.until
            }
            if let until { expire(token.id, at: until) }
        } catch {
            // A connection that only refused this one is still good for everything else.
            switch error {
            case .commandFailed, .refused, .unexpectedMessage: return
            default: throw error
            }
        }
    }

    /// Lets the token go at its deadline, with the connection open or not.
    private func expire(_ token: UUID, at until: ContinuousClock.Instant) {
        Task { [weak self, sleep] in
            await sleep(until)
            self?.shared.withLock { shared in
                guard shared.token?.id == token, let deadline = shared.token?.until, deadline <= until else { return }
                shared.token = nil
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
        // Whoever asked for it may have gone while the connection was waited for.
        try Task.checkCancellation()
        let token = shared.withLock { $0.token?.id }
        do {
            return try await send()
        } catch {
            guard case .refused(_, .faceIDNeeded) = error else { throw error }
            try await prove(on: session, for: tap, refused: error, unlessCheckedSince: token)
            // Whoever asked for it may have gone while the face was asked. A `CancellationError`
            // from here is a refusal too: nothing was sent again.
            try Task.checkCancellation()
            return try await send()
        }
    }

    /// Checks the connection, joining a prompt already shown for it. One checked since the change
    /// was first sent needs no prompt. A proof that asked no one, or that everyone left, is waited
    /// out, and then this tap has its own.
    private func prove(
        on session: HostSession, for tap: ControlTap, refused: ConnectionError, unlessCheckedSince before: UUID?
    ) async throws {
        let id = ObjectIdentifier(session)
        while true {
            let (proof, isOwn) = shared.withLock { shared -> (Proof?, Bool) in
                if let token = shared.token, token.checked == id, token.id != before { return (nil, false) }
                if let running = shared.proofs[id] {
                    if running.waiting > 0 { shared.proofs[id]?.waiting += 1 }
                    return (running, false)
                }
                let proof = Proof(task: proving(on: session, for: tap, refused: refused))
                shared.proofs[id] = proof
                return (proof, true)
            }
            guard let proof else { return }
            guard proof.waiting > 0 else {
                _ = try? await Self.value(of: proof.task)
                try Task.checkCancellation()
                continue
            }
            let outcome = try await withTaskCancellationHandler {
                try await Self.value(of: proof.task)
            } onCancel: {
                leave(proof.id, on: id)
            }
            switch outcome {
            case .checked: return
            case .tapSpent where isOwn: throw refused
            case .tapSpent: continue
            }
        }
    }

    /// Called under the lock, which its end waits for, so it ends no sooner than it is kept.
    private func proving(on session: HostSession, for tap: ControlTap, refused: ConnectionError) -> Task<Proof.Outcome, any Error> {
        Task {
            defer { shared.withLock { $0.proofs[ObjectIdentifier(session)] = nil } }
            return try await prompt(on: session, for: tap, refused: refused)
        }
    }

    /// What the proof came to. Cancelled, its waiter is let go at once, though the proof goes on for others.
    private static func value(of proof: Task<Proof.Outcome, any Error>) async throws -> Proof.Outcome {
        let (outcomes, sink) = AsyncThrowingStream<Proof.Outcome, any Error>.makeStream()
        Task {
            do {
                sink.yield(try await proof.value)
                sink.finish()
            } catch {
                sink.finish(throwing: error)
            }
        }
        for try await outcome in outcomes { return outcome }
        throw CancellationError()
    }

    /// A change that waited for a proof was cancelled.
    private func leave(_ proof: UUID, on session: ObjectIdentifier) {
        let abandoned = shared.withLock { shared -> Task<Proof.Outcome, any Error>? in
            guard shared.proofs[session]?.id == proof else { return nil }
            shared.proofs[session]?.waiting -= 1
            return shared.proofs[session]?.waiting == 0 ? shared.proofs[session]?.task : nil
        }
        // Outside the lock: the keyring hears of it.
        abandoned?.cancel()
    }

    private enum PromptTurnOutcome: Sendable {
        case signed(Data)
        case tapSpent
        /// The turn came too late for the nonce.
        case staleNonce
    }

    /// How old a nonce may be when its prompt's turn comes: it lives a minute at the host, and the
    /// face and the check take some of that.
    static let freshNonce = Duration.seconds(30)

    /// Asks the host which key it has and for a nonce, then prompts in the phone's turn, which only
    /// the face holds. A nonce that grew old while the turn was waited for is asked for again.
    private func prompt(on session: HostSession, for tap: ControlTap, refused: ConnectionError) async throws -> Proof.Outcome {
        do {
            // Two keys are kept during a replacement, and only one is in force.
            guard let key = try await status(on: session).status.keyID, try keyring.keys(for: session.hostID).contains(key) else {
                throw ControlError.keyNotHere
            }
            while true {
                let nonceAsked = elapsed()
                let nonce = try await session.controlRequest(ControlNonceCommand(), within: limit).nonce
                let turn = try await prompts.hold { () async throws -> PromptTurnOutcome in
                    guard elapsed() - nonceAsked < Self.freshNonce else { return .staleNonce }
                    guard await keyring.isAppActive else { throw refused }
                    try Task.checkCancellation()
                    guard tap.prompts() else { return .tapSpent }
                    let message = ControlSignature.message(nonce: nonce.data, hostID: session.hostID, deviceID: session.deviceID)
                    return .signed(try await keyring.sign(message, with: key, for: session.hostID, reason: tap.reason))
                }
                switch turn {
                case .staleNonce: continue
                case .tapSpent: return .tapSpent
                case .signed(let signature):
                    try Task.checkCancellation()
                    try await check(nonce: nonce, signature: signature, with: key, on: session, refused: refused)
                    return .checked
                }
            }
        } catch let error as ConnectionError where error.mayHaveArrived {
            // Of these only the check may have arrived. The change was refused, and did nothing.
            throw error.isLost && error != .timedOut ? ConnectionError.notConnected : refused
        }
    }

    private func check(
        nonce: TerminalBytes, signature: Data, with key: KeyID, on session: HostSession, refused: ConnectionError
    ) async throws(ConnectionError) {
        let asked = elapsed()
        let check = ControlCheckCommand(nonce: nonce, signature: TerminalBytes(signature))
        guard case .checked(let bytes, let endsIn) = try await session.controlRequest(check, within: limit) else { throw refused }
        changes.checked(with: key, of: session.hostID)
        let token = Token(
            bytes: bytes, hostID: session.hostID, deviceID: session.deviceID, key: key, checked: ObjectIdentifier(session),
            until: asked + endsIn)
        shared.withLock { $0.token = token }
        expire(token.id, at: token.until)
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
        let host = session.hostID
        try changes.begin(for: host, keys: try keyring.keys(for: host))
        defer { changes.end(for: host) }
        let (publicKey, key) = try await makeKey(for: host)
        let command = ControlEnrollCommand(publicKey: TerminalBytes(publicKey), proof: TerminalBytes(code.proof(publicKey: publicKey)))
        let sent = elapsed()
        do throws(ConnectionError) {
            switch try await session.controlRequest(command, within: limit) {
            case .waiting:
                changes.settled(key, for: host)
                return ControlSetup(keyID: key, codeWasUsed: false, sentAt: sent)
            case .alreadyUsed:
                letGo(key, of: host, saying: try? await status().status)
                return ControlSetup(keyID: key, codeWasUsed: true, sentAt: sent)
            }
        } catch {
            // After a lost reply the human may allow it yet.
            if error.refusal != nil { letGo(key, of: host, saying: try? await status().status) }
            if !error.mayHaveArrived && error.refusal == nil { unsent(key, of: host) }
            throw error
        }
    }

    /// Deletes a key that never left this device, as when its connection ended before the request.
    private func unsent(_ key: KeyID, of host: KeyID) {
        keyring.delete(key, for: host)
        changes.settled(key, for: host)
    }

    /// A new key, about to be sent. No face is tried for an asker who has gone, and a key made
    /// meanwhile is not sent, nor kept.
    private func makeKey(for host: KeyID) async throws -> (publicKey: Data, id: KeyID) {
        let publicKey = try await prompts.hold { [keyring] in
            try Task.checkCancellation()
            return try await keyring.make(for: host)
        }
        let key = KeyID(publicKey: publicKey)
        guard !Task.isCancelled else {
            keyring.delete(key, for: host)
            throw CancellationError()
        }
        changes.sends(key, to: host)
        return (publicKey, key)
    }

    /// Deletes a key the host refused, if its status then names it neither in force nor waiting.
    /// Without one it stays.
    private func letGo(_ key: KeyID, of host: KeyID, saying status: ControlStatus?) {
        guard let status, status.keyID != key, status.pendingKeyID != key else { return }
        keyring.delete(key, for: host)
        changes.settled(key, for: host)
    }

    /// Replaces the key in force with a new one, with the recovery code a person typed. What is
    /// not a code throws, and nothing is made or sent.
    public func recover(typed: String) async throws -> ControlRecovery {
        let code = try ControlRecoveryCode(typed: typed)
        let session = try await offeringLink()
        let host = session.hostID
        try changes.begin(for: host, keys: try keyring.keys(for: host))
        defer { changes.end(for: host) }
        let (publicKey, key) = try await makeKey(for: host)
        changes.recovers(with: key, of: host)
        var refusal: String?
        do throws(ConnectionError) {
            let command = ControlRecoverCommand(code: code.bytes, publicKey: TerminalBytes(publicKey))
            _ = try await session.controlRequest(command, within: limit)
        } catch {
            if !error.mayHaveArrived && error.refusal == nil {
                unsent(key, of: host)
                changes.recoveryIsOver(with: key, of: host)
                throw error
            }
            refusal = error.refusal
        }
        // Whatever it answered, only what it then has says whether the code is spent.
        let status = try? await status().status
        if refusal != nil {
            letGo(key, of: host, saying: status)
            if let status, status.keyID != key { changes.recoveryIsOver(with: key, of: host) }
        }
        // The key of this try, or of one before it that had worked unheard and spent the code.
        if let inForce = status?.keyID, changes.isRecovering(with: inForce, of: host) {
            shared.withLock { $0.token = nil }
            changes.recoveryIsOver(with: inForce, of: host)
            return .recovered(inForce)
        }
        return refusal.map(ControlRecovery.refused) ?? .unconfirmed(key)
    }

    /// Forgets this device's key at the host. Those that are here go once it answered and a status
    /// names none of them and none that waits: this one's, or the first that does.
    public func forget(from tap: ControlTap) async throws -> ControlForgetting {
        let session = try await offeringLink()
        let host = session.hostID
        let before = try keyring.keys(for: host)
        try changes.begin(for: host, keys: before)
        defer { changes.end(for: host) }
        let deletable = changes.deletable(before, of: host)
        do {
            _ = try await change(on: session, from: tap) { [limit] () async throws(ConnectionError) in
                try await session.controlRequest(ControlForgetCommand(), within: limit)
            }
        } catch let error as ConnectionError where error.mayHaveArrived {
            changes.forgets(deletable, of: host)
            return .unconfirmed
        }
        shared.withLock { $0.token = nil }
        changes.forgets(deletable, of: host)
        // Deletes them, if it names none.
        guard let status = try? await status().status, let keys = try? keyring.keys(for: host), hasNone(of: keys, status)
        else { return .unconfirmed }
        return keys.isEmpty ? .forgotten : .forgottenOnHost
    }

    /// Whether the host has none of these keys in force, and none waits.
    private func hasNone(of keys: [KeyID], _ status: ControlStatus) -> Bool {
        status.pendingKeyID == nil && !(status.keyID.map(keys.contains) ?? false)
    }

    private func finishForgetting(_ status: ControlStatus, among deletable: Set<KeyID>, for host: KeyID) {
        guard let keys = try? keyring.keys(for: host), hasNone(of: keys, status) else { return }
        for key in changes.takeForgetting(deletable, of: host) { keyring.delete(key, for: host) }
    }

    /// Deletes those of `deletable` that were made before the key in force. One that waits at the
    /// host may yet be allowed.
    private func deleteReplacedKeys(_ status: ControlStatus, among deletable: Set<KeyID>, for host: KeyID) {
        guard let key = status.keyID, let keys = try? keyring.keys(for: host), let index = keys.firstIndex(of: key) else { return }
        for replaced in keys[..<index] where deletable.contains(replaced) && replaced != status.pendingKeyID {
            keyring.delete(replaced, for: host)
        }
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
    public var refusal: String? {
        switch self {
        case .commandFailed(let words), .refused(let words, _): words
        default: nil
        }
    }
}
