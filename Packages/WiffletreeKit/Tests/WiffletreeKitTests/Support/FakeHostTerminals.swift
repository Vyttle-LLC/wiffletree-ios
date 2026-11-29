import CryptoKit
import Foundation
@testable import WiffletreeKit

/// What the fake host knows of terminals, for one device.
struct FakeTerminals {
    /// What happens to the next input, instead of applying and answering it.
    enum InputFault {
        case dropBeforeApplying, dropAfterApplying, hold, full
        case refuse(String)
        /// Takes other commands meanwhile, and once the stream ends applies it or has no room.
        case late(AsyncStream<Void>, applies: Bool)
    }

    struct Session {
        var channel: PipeEnd?
        /// Everything the shell printed; what is before `ringStart` is gone.
        var printed = Data()
        var ringStart = 0
        var sent = 0
        /// The highest offset ever sent, over every attachment.
        var everSent = 0
        var acked = 0
        var typed = Data()
        var nextInput: UInt64 = 1
        var size: [Int]
        var token: Data
        /// When the last Face ID signature was, by `FakeTerminals.now`.
        var signedAt: Duration
    }

    static let ringLimit = 1024 * 1024
    static let window = 256 * 1024
    static let pieceLimit = 64 * 1024

    var enabled = false
    var networkAllowed = true
    /// The monotonic clock tokens expire by.
    var now = Duration.zero
    var key: Data?
    /// The code the host shows to set a device up, until it is closed, forgotten or answered.
    struct Setup {
        let secret: Data
        let device: KeyID
        let openedAt: Duration
        /// The key of the first right proof, which spent the secret.
        var key: Data?
        var requestedAt = Duration.zero
        /// Another key came with a right proof, which the host's card warns of.
        var otherKeyOffered = false
    }
    static let codeLife = Duration.seconds(120)
    static let answerLimit = Duration.seconds(600)
    var setup: Setup?
    /// Every enrolment that came, as its fields.
    var enrolments: [[String: String]] = []
    var nonces: [ObjectIdentifier: Data] = [:]
    var sessions: [String: Session] = [:]
    /// Sessions that ended while detached.
    var ended: [String: (session: Session, reason: String, exitStatus: Int?)] = [:]
    var turnedOff: [(device: String, terminal: String?)] = []
    var inputFaults: [InputFault] = []
    /// The seq of each input that came, applied or not.
    var inputSeqs: [UInt64] = []
    var acks: [UInt64] = []
    var froms: [UInt64] = []
    /// Every piece of input that came, in order.
    var inputs: [Data] = []
    /// Refuses the next attach with these words.
    var attachRefusal: String?
    /// What the next attach answers as `to`, when the rest was printed while it answered.
    var attachTo: Int?
    /// What the next attach answers as `from`, wrongly.
    var attachFrom: Int?
    /// Replays only as far as the window allows, then as acks come, instead of all at once.
    var replaysInSteps = false
    /// Acks beyond what was ever sent.
    var refusedAcks = 0
    /// Refuses this many acks.
    var ackRefusals = 0
    /// Sent to the connection just before the reply to its next attach, such as old output.
    var beforeAttachReply: [String] = []
    /// Ends the session as its next attach comes, before anything is checked.
    var endsBeforeAttach: (reason: String, exitStatus: Int)?
    /// Ends this session before the next status is told.
    var endsBeforeStatus: String?
    /// Sends output before the reply to `open`.
    var printsBeforeOpenReply: Data?

    static let tokenLife = Duration.seconds(300)

    mutating func detachAll() {
        for id in sessions.keys {
            sessions[id]!.channel = nil
            trim(id)
        }
    }

    mutating func trim(_ id: String) {
        guard let session = sessions[id], session.channel == nil else { return }
        sessions[id]!.ringStart = max(session.ringStart, session.printed.count - Self.ringLimit)
    }
}

extension FakeHost {
    private struct Refusal: Error { let words: String }
    private struct FaceIDNeeded: Error {}

    /// Offers terminals with `key` allowed, as the human does after an enrolment.
    func allowTerminals(key: Data) {
        capabilities = ["events", "files", "terminal"]
        terminals.enabled = true
        terminals.key = key
    }

    func allowPendingKey() {
        terminals.key = terminals.setup!.key!
        terminals.setup = nil
        terminals.enabled = true
    }

    /// The host shows a setup code for `device`, voiding any before it with its request.
    func openSetup(secret: Data, for device: KeyID) -> String {
        terminals.setup = .init(secret: secret, device: device, openedAt: terminals.now)
        return Self.line(["terminal_secret": secret.base64EncodedString(), "host_id": id.hex, "device_id": device.hex])
    }

    /// The proof is put together here, not by the code under test.
    private func enroll(key: Data?, proof: Data?, from device: KeyID) throws -> String {
        let refusal = Refusal(words: "That code no longer works. Show a new one on \(name)")
        guard let setup = terminals.setup, setup.device == device, let key, let proof else { throw refusal }
        let life = setup.key == nil ? setup.openedAt + FakeTerminals.codeLife : setup.requestedAt + FakeTerminals.answerLimit
        guard terminals.now < life else { throw refusal }
        var message = Data("wiffletree-terminal-enroll-v1".utf8)
        for field in [key, id.bytes, device.bytes] { message += [0, 0, 0, UInt8(field.count)] + field }
        guard key.count == 65, HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: message, using: SymmetricKey(data: setup.secret))
        else { throw refusal }
        guard let first = setup.key else {
            let now = terminals.now
            terminals.setup!.key = key
            terminals.setup!.requestedAt = now
            return "waiting"
        }
        guard first != key else { return "waiting" }
        terminals.setup!.otherKeyOffered = true
        return "already_used"
    }

    func setTerminals(_ change: @Sendable (inout FakeTerminals) -> Void) {
        change(&terminals)
    }

    func offer(_ capabilities: [String]) {
        self.capabilities = capabilities
    }

    /// The shell prints.
    func printed(_ data: Data, in id: String) async {
        terminals.sessions[id]!.printed.append(data)
        terminals.trim(id)
        await pump(id)
    }

    /// Drops every connection, and the shell prints before any comes back.
    func dropConnections(thenPrint data: Data, in id: String) async {
        dropConnections()
        await printed(data, in: id)
    }

    /// Drops every connection, and the session ends before any comes back.
    func dropConnections(thenEnd id: String, reason: String, exitStatus: Int? = nil) async {
        dropConnections()
        await endTerminal(id, reason: reason, exitStatus: exitStatus)
    }

    func endTerminal(_ id: String, reason: String, exitStatus: Int? = nil) async {
        guard let session = terminals.sessions.removeValue(forKey: id) else { return }
        guard let channel = session.channel else {
            terminals.ended[id] = (session, reason, exitStatus)
            return
        }
        for (offset, chunk) in chunks(of: session, upTo: session.printed.count) {
            try? await channel.send(Self.output(id, offset, chunk))
        }
        try? await channel.send(Self.closed(id, reason, exitStatus))
    }

    /// Another connection takes the session over.
    func takeOver(_ id: String) async {
        let channel = terminals.sessions[id]!.channel
        terminals.sessions[id]!.channel = nil
        try? await channel?.send(Self.closed(id, "taken_over", nil))
    }

    /// Any frame, to the connection attached to a session.
    func sendRaw(_ json: String, to id: String) async {
        try? await terminals.sessions[id]!.channel?.send(json)
    }

    private func pump(_ id: String) async {
        guard let session = terminals.sessions[id], let channel = session.channel else { return }
        let limit = min(session.printed.count, session.acked + FakeTerminals.window)
        guard limit > session.sent else { return }
        terminals.sessions[id]!.sent = limit
        terminals.sessions[id]!.everSent = max(session.everSent, limit)
        for (offset, chunk) in chunks(of: session, upTo: limit) {
            try? await channel.send(Self.output(id, offset, chunk))
        }
    }

    private func chunks(of session: FakeTerminals.Session, upTo limit: Int) -> [(Int, Data)] {
        stride(from: session.sent, to: limit, by: FakeTerminals.pieceLimit).map {
            ($0, Data(session.printed[$0 ..< min($0 + FakeTerminals.pieceLimit, limit)]))
        }
    }

    func terminalCommand(_ type: String, _ command: [String: Any], id: String, from device: KeyID, on channel: PipeEnd) async throws {
        func answer(_ result: [String: Any] = [:]) async throws {
            try await channel.send(Self.line(["version": 2, "id": id, "result": result, "error": NSNull()]))
        }
        func data(_ field: String) -> Data? { (command[field] as? String).flatMap { Data(base64Encoded: $0) } }
        let terminalID = command["terminal_id"] as? String ?? ""
        let size = [command["cols"] as? Int ?? 0, command["rows"] as? Int ?? 0]
        do {
            switch type {
            case "terminal_status":
                if let id = terminals.endsBeforeStatus {
                    terminals.endsBeforeStatus = nil
                    await endTerminal(id, reason: "exited", exitStatus: 7)
                }
                return try await answer(status())
            case "terminal_enroll":
                terminals.enrolments.append(command.compactMapValues { $0 as? String })
                return try await answer([try enroll(key: data("public_key"), proof: data("proof"), from: device): [String: Any]()])
            case "terminal_forget":
                terminals.key = nil
                terminals.setup = nil
                terminals.enabled = false
                for session in terminals.sessions.keys { await endTerminal(session, reason: "revoked") }
                return try await answer()
            case "terminal_devices":
                return try await answer(["devices": terminalDevices()])
            case "terminal_turn_off":
                precondition(command.keys.contains("terminal_id"))
                terminals.turnedOff.append((command["device_id"] as! String, command["terminal_id"] as? String))
                if let stopped = command["terminal_id"] as? String {
                    await endTerminal(stopped, reason: "stopped")
                } else {
                    terminals.enabled = false
                    terminals.key = nil
                    for session in terminals.sessions.keys { await endTerminal(session, reason: "revoked") }
                }
                return try await answer()
            default:
                guard terminals.enabled else { throw Refusal(words: "Terminal is off for this device. Allow it on \(name)") }
                guard terminals.networkAllowed else { throw Refusal(words: "Connect to your VPN to use Terminal on \(name)") }
            }
            switch type {
            case "terminal_nonce":
                let nonce = Data(SHA256.hash(data: Data(UUID().uuidString.utf8)))
                terminals.nonces[ObjectIdentifier(channel)] = nonce
                try await answer(["nonce": nonce.base64EncodedString()])
            case "terminal_open":
                try checkSignature(.open, data("signature"), nonce: data("nonce"), terminalID: "", from: device, on: channel)
                let opened = UUID().uuidString
                let token = Self.randomToken()
                terminals.sessions[opened] = .init(channel: channel, size: size, token: token, signedAt: terminals.now)
                if let early = terminals.printsBeforeOpenReply { await printed(early, in: opened) }
                try await answer(["opened": ["terminal_id": opened, "resume_token": token.base64EncodedString()]])
            case "terminal_attach":
                try await attach(terminalID, command, size, data: data, from: device, on: channel, answer: answer)
            case "terminal_input":
                try await input(terminalID, seq: (command["seq"] as! NSNumber).uint64Value, data("bytes")!, requestID: id, on: channel, answer: answer)
            case "terminal_resize":
                _ = try attached(terminalID, channel)
                terminals.sessions[terminalID]!.size = size
                try await answer()
            case "terminal_ack":
                let session = try attached(terminalID, channel)
                let offset = (command["offset"] as! NSNumber).uint64Value
                terminals.acks.append(offset)
                if terminals.ackRefusals > 0 {
                    terminals.ackRefusals -= 1
                    throw Refusal(words: "Not now")
                }
                guard Int(offset) <= session.everSent else {
                    terminals.refusedAcks += 1
                    throw Refusal(words: "That was not sent")
                }
                terminals.sessions[terminalID]!.acked = max(session.acked, Int(offset))
                try await answer()
                await pump(terminalID)
            case "terminal_close":
                guard terminals.sessions[terminalID] != nil else { throw Refusal(words: "That terminal has ended") }
                try await answer()
                await endTerminal(terminalID, reason: "closed")
            default:
                throw Refusal(words: "Unknown command \(type)")
            }
        } catch let refusal as Refusal {
            try await channel.send(Self.line(["version": 2, "id": id, "result": NSNull(), "error": refusal.words]))
        } catch is FaceIDNeeded {
            try await answer(["face_id_needed": [String: Any]()])
        }
    }

    private func attach(
        _ id: String, _ command: [String: Any], _ size: [Int], data: (String) -> Data?,
        from device: KeyID, on channel: PipeEnd, answer: ([String: Any]) async throws -> Void
    ) async throws {
        if let ending = terminals.endsBeforeAttach {
            terminals.endsBeforeAttach = nil
            for line in terminals.beforeAttachReply { try await channel.send(line) }
            await endTerminal(id, reason: ending.reason, exitStatus: ending.exitStatus)
        }
        if let refusal = terminals.attachRefusal {
            terminals.attachRefusal = nil
            throw Refusal(words: refusal)
        }
        // The check comes first, and says nothing about whether the session exists.
        if let token = data("resume_token") {
            let held = terminals.sessions[id] ?? terminals.ended[id]?.session
            guard let held, token == held.token, terminals.now < held.signedAt + FakeTerminals.tokenLife else { throw FaceIDNeeded() }
        } else {
            try checkSignature(.attach, data("signature"), nonce: data("nonce"), terminalID: id, from: device, on: channel)
            terminals.sessions[id]?.token = Self.randomToken()
            let now = terminals.now
            terminals.sessions[id]?.signedAt = now
        }
        if let ended = terminals.ended[id] {
            return try await answer(["ended": ["reason": ended.reason, "exit_status": ended.exitStatus.map { $0 as Any } ?? NSNull(), "later": 1] as [String: Any]])
        }
        guard let session = terminals.sessions[id] else { throw Refusal(words: "That terminal has ended") }
        for line in terminals.beforeAttachReply { try await channel.send(line) }
        terminals.beforeAttachReply = []
        if let old = session.channel, old !== channel { try? await old.send(Self.closed(id, "taken_over", nil)) }
        let asked = (command["from"] as! NSNumber).intValue
        terminals.froms.append(UInt64(asked))
        guard asked <= session.printed.count else { throw Refusal(words: "The terminal has not printed that much") }
        let from = max(asked, session.ringStart)
        terminals.sessions[id]!.channel = channel
        terminals.sessions[id]!.size = size
        terminals.sessions[id]!.sent = from
        terminals.sessions[id]!.acked = from
        let to = terminals.attachTo ?? session.printed.count
        let told = terminals.attachFrom ?? from
        (terminals.attachTo, terminals.attachFrom) = (nil, nil)
        try await answer(["attached": ["from": told, "to": to, "next_input": session.nextInput, "resume_token": session.token.base64EncodedString()] as [String: Any]])
        if terminals.replaysInSteps { return await pump(id) }
        // All of the ring is replayed; only reading on waits for acks.
        // It may have ended while the reply went out.
        guard let replay = terminals.sessions[id] else { return }
        terminals.sessions[id]!.sent = replay.printed.count
        terminals.sessions[id]!.everSent = replay.printed.count
        for (offset, chunk) in chunks(of: replay, upTo: replay.printed.count) {
            try await channel.send(Self.output(id, offset, chunk))
        }
    }

    private func input(_ id: String, seq: UInt64, _ bytes: Data, requestID: String, on channel: PipeEnd, answer: ([String: Any]) async throws -> Void) async throws {
        let session = try attached(id, channel)
        terminals.inputSeqs.append(seq)
        terminals.inputs.append(bytes)
        guard !bytes.isEmpty, bytes.count <= FakeTerminals.pieceLimit else { throw Refusal(words: "Too much input at once") }
        guard seq <= session.nextInput else { throw Refusal(words: "Input is missing before that") }
        func apply() {
            guard seq == session.nextInput else { return }
            terminals.sessions[id]!.typed.append(bytes)
            terminals.sessions[id]!.nextInput += 1
        }
        switch terminals.inputFaults.isEmpty ? nil : terminals.inputFaults.removeFirst() {
        case nil:
            apply()
            try await answer(["next_input": Int(terminals.sessions[id]!.nextInput), "full": false])
        case .full:
            try await answer(["next_input": Int(session.nextInput), "full": true])
        case .dropBeforeApplying:
            dropConnections()
        case .dropAfterApplying:
            apply()
            dropConnections()
        case .hold:
            break
        case .refuse(let words):
            throw Refusal(words: words)
        case .late(let released, let applies):
            let requestID = requestID
            Task {
                for await _ in released {}
                if applies, seq == terminals.sessions[id]!.nextInput {
                    terminals.sessions[id]!.typed.append(bytes)
                    terminals.sessions[id]!.nextInput += 1
                }
                let result: [String: Any] = ["next_input": Int(terminals.sessions[id]!.nextInput), "full": !applies]
                try await channel.send(Self.line(["version": 2, "id": requestID, "result": result, "error": NSNull()]))
            }
        }
    }

    private func attached(_ id: String, _ channel: PipeEnd) throws -> FakeTerminals.Session {
        guard let session = terminals.sessions[id], session.channel === channel else { throw Refusal(words: "That terminal has ended") }
        return session
    }

    /// Spends the connection's nonce and checks the signature over bytes put together here, not
    /// by the code under test.
    private func checkSignature(
        _ action: TerminalSignature.Action, _ signature: Data?, nonce: Data?, terminalID: String, from device: KeyID, on channel: PipeEnd
    ) throws {
        let spent = terminals.nonces.removeValue(forKey: ObjectIdentifier(channel))
        var message = Data("wiffletree-terminal-v1".utf8)
        for field in [Data((action == .open ? "open" : "attach").utf8), nonce ?? Data(), id.bytes, device.bytes, Data(terminalID.utf8)] {
            message += [0, 0, 0, UInt8(field.count)] + field
        }
        guard let spent, spent == nonce, let signature, let key = terminals.key,
              let parsed = try? P256.Signing.ECDSASignature(rawRepresentation: signature),
              try P256.Signing.PublicKey(x963Representation: key).isValidSignature(parsed, for: message)
        else { throw FaceIDNeeded() }
    }

    private func status() -> [String: Any] {
        [
            "enabled": terminals.enabled,
            "pending_key_id": terminals.setup?.key.map { KeyID(publicKey: $0).hex as Any } ?? NSNull(),
            "key_id": terminals.key.map { KeyID(publicKey: $0).hex as Any } ?? NSNull(), "network_allowed": terminals.networkAllowed,
            "sessions": summaries(),
            "a_field_from_the_future": true
        ]
    }

    private func summaries() -> [[String: Any]] {
        terminals.sessions.map { id, session in [
            "terminal_id": id, "opened_at": 1_795_000_000_000, "attached": session.channel != nil,
            "ends_at": session.channel == nil ? 1_795_000_600_000 as Any : NSNull()
        ] }
    }

    private func terminalDevices() -> [[String: Any]] {
        devices.keys.map { ["device_id": $0.hex, "name": "Michael's iPhone", "enabled": terminals.enabled, "sessions": summaries(), "later": 1] }
    }

    private static func randomToken() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    static func output(_ id: String, _ offset: Int, _ bytes: Data) -> String {
        line(["terminal_output": ["terminal_id": id, "offset": offset, "bytes": bytes.base64EncodedString(), "later": 1] as [String: Any]])
    }

    static func closed(_ id: String, _ reason: String, _ exitStatus: Int?) -> String {
        line(["terminal_closed": ["terminal_id": id, "reason": reason, "exit_status": exitStatus.map { $0 as Any } ?? NSNull(), "later": 1] as [String: Any]])
    }
}
