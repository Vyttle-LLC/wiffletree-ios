import CryptoKit
import Foundation
@testable import WiffletreeKit

/// What the fake host knows of Face ID for Control, for one device, put together here from the
/// contract and not from the code under test.
struct FakeControl {
    /// What happens to the next command of a type, instead of answering it as it would be.
    enum Fault: Sendable {
        /// Drops the connection: before running the command, or after, so its reply is lost.
        case dropBefore, dropAfter
        /// Answers this refusal. `code` is raw JSON.
        case refuse(String, code: String?)
        /// Answers this as the result, raw JSON.
        case answer(String)
        /// Runs it and answers once the stream ends, taking other commands meanwhile.
        case late(AsyncStream<Void>)
        /// Never answers.
        case ignore
        /// Runs it, and answers a result no one can read.
        case garble
        /// Runs it, and answers a refusal.
        case runThenRefuse
        /// Answers nothing, and runs it once the stream ends.
        case lost(AsyncStream<Void>)
    }

    static let life = Duration.seconds(300)
    static let words = "Face ID is needed for this on Studio Mac"
    static let notSetUpWords = "Studio Mac needs Face ID for this, and this device isn't set up for it. Set it up on Studio Mac"

    var level = "control"
    var runsWhatAClosedConnectionHeld = false
    var required = false
    var number: UInt64 = 1
    var change: String? = String(repeating: "a1", count: 16)
    /// A host from before the switch sends neither of its two fields.
    var sendsSwitch = true
    var key: Data?
    var code: Data?
    var setupSecret: Data?
    var pendingKey: Data?
    /// What the human at the host sees: another key came with a right proof.
    var otherKeyOffered = false
    var now = Duration.zero
    var faults: [String: [Fault]] = [:]
    var token: Data?
    var tokens: [Data] = []
    var mark: (channel: ObjectIdentifier, until: Duration)?
    var nonces: [ObjectIdentifier: Data] = [:]
    var sentNonces: [Data] = []

    /// Every command as it came, its fields in order.
    var received: [String] = []
    var hellos: [[String]] = []
    var sentKeys: [Data] = []
    /// What was run: messages by id, answers by item, and each other change.
    var messages: [String: String] = [:]
    var ran: [String] = []
    var answers: [String: String] = [:]
    var uploads: [String: Data] = [:]

    static let checked: Set<String> = [
        "send", "send_to_assistant", "create_ticket", "upload_attachment", "resolve_attention", "dismiss_attention", "a_change"
    ]
}

extension FakeHost {
    func setControl(_ change: @Sendable (inout FakeControl) -> Void) {
        change(&control)
    }

    func fault(_ type: String, _ faults: FakeControl.Fault...) {
        control.faults[type, default: []] += faults
    }

    /// The human at the host turns the switch.
    func turnSwitch(_ required: Bool, number: UInt64? = nil) {
        control.required = required
        control.number = number ?? control.number + 1
    }

    /// The host shows a setup code for `device`.
    func openControlSetup(for device: KeyID, host: KeyID? = nil) -> String {
        let secret = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        control.setupSecret = secret
        control.pendingKey = nil
        return Self.line(["control_secret": secret.base64EncodedString(), "host_id": (host ?? id).hex, "device_id": device.hex])
    }

    /// The code that shows, or a new one once its request was allowed.
    func shownControlSetup(for device: KeyID) -> String {
        guard let secret = control.setupSecret else { return openControlSetup(for: device) }
        return Self.line(["control_secret": secret.base64EncodedString(), "host_id": id.hex, "device_id": device.hex])
    }

    /// Another code for the same setup, leaving the request that waits: one more proof is another key's.
    func reopenControlSetup(for device: KeyID) -> String {
        let pending = control.pendingKey
        defer { control.pendingKey = pending }
        return openControlSetup(for: device)
    }

    /// The human clicks Allow.
    func allowPendingControl() {
        control.key = control.pendingKey
        control.pendingKey = nil
        control.code = nil
        control.mark = nil
        control.token = nil
    }

    func allowPendingControlIfAny() {
        if control.pendingKey != nil { allowPendingControl() }
    }

    func setCapabilities(_ capabilities: [String]) {
        self.capabilities = capabilities
    }

    /// Answers the commands of Face ID and those that need a check. False for one that is neither
    /// and has no fault.
    func controlAnswered(_ type: String, _ command: [String: Any], id: String, from device: KeyID, on channel: PipeEnd) async throws -> Bool {
        let text = String(decoding: try JSONSerialization.data(withJSONObject: command, options: .sortedKeys), as: UTF8.self)
        control.received.append(text)
        var fault: FakeControl.Fault?
        if let first = control.faults[type]?.first {
            control.faults[type]?.removeFirst()
            fault = first
        }
        switch fault {
        case .dropBefore:
            channel.close()
            return true
        case .ignore:
            return true
        case .refuse(let words, let code):
            try await channel.send(Self.refusal(id, words, code: code))
            return true
        case .answer(let json):
            try await channel.send(#"{"version": 2, "id": "\#(id)", "result": \#(json), "error": null}"#)
            return true
        case .lost(let gate):
            let channelID = ObjectIdentifier(channel)
            Task { [self, gate, channel, text, id, device, channelID] in
                for await _ in gate {}
                // As the contract has it, unless a test says that this host does not keep to it.
                if channel.isClosed, !control.runsWhatAClosedConnectionHeld { return }
                runLost(text, id: id, from: device, on: channelID)
            }
            return true
        default: break
        }
        guard type.hasPrefix("control_") || FakeControl.checked.contains(type) else { return false }
        // Once the connection is closed, whatever it still holds is refused and not run.
        if channel.isClosed, type != "control_forget" { return true }
        let line = answer(type, command, id: id, from: device, on: ObjectIdentifier(channel))
        switch fault {
        case .dropAfter:
            channel.close()
        case .garble:
            try await channel.send(#"{"version": 2, "id": "\#(id)", "result": 7, "error": null}"#)
        case .runThenRefuse:
            try await channel.send(Self.refusal(id, "Something went wrong", code: nil))
        case .late(let gate):
            Task { [gate, channel, line] in
                for await _ in gate {}
                try? await channel.send(line)
            }
        default:
            try await channel.send(line)
        }
        return true
    }

    private func runLost(_ text: String, id: String, from device: KeyID, on channel: ObjectIdentifier) {
        let command = try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
        _ = answer(command["type"] as! String, command, id: id, from: device, on: channel)
    }

    private static func refusal(_ id: String, _ words: String, code: String?) -> String {
        let code = code.map { #", "code": \#($0)"# } ?? ""
        return #"{"version": 2, "id": "\#(id)", "result": null, "error": "\#(words)"\#(code), "host_ms": 1}"#
    }

    private func answer(_ type: String, _ command: [String: Any], id: String, from device: KeyID, on channel: ObjectIdentifier) -> String {
        func data(_ field: String) -> Data? { (command[field] as? String).flatMap { Data(base64Encoded: $0) } }
        func result(_ value: Any) -> String { Self.line(["version": 2, "id": id, "result": value, "error": NSNull()]) }
        func refuse(_ words: String, _ code: String? = nil) -> String { Self.refusal(id, words, code: code.map { "\"\($0)\"" }) }
        let isChecked = control.mark.map { $0.channel == channel && control.now < $0.until } ?? false
        let unchecked = control.key == nil
            ? refuse(FakeControl.notSetUpWords, "face_id_not_set_up") : refuse(FakeControl.words, "face_id_needed")
        if control.level != "control" { return refuse("View only: Studio Mac refuses changes from this device") }
        if FakeControl.checked.contains(type) {
            if control.required, !isChecked { return unchecked }
            return run(type, command, result: result, refuse: { refuse($0) })
        }
        switch type {
        case "control_status":
            return result(status(isChecked: isChecked))
        case "control_enroll":
            guard let key = data("public_key"), let secret = control.setupSecret else { return refuse("That code no longer works. Show a new one on Studio Mac") }
            control.sentKeys.append(key)
            var message = Data("wiffletree-control-enroll-v1".utf8)
            for field in [key, self.id.bytes, device.bytes] { message += [0, 0, 0, UInt8(field.count)] + field }
            guard HMAC<SHA256>.isValidAuthenticationCode(data("proof") ?? Data(), authenticating: message, using: SymmetricKey(data: secret))
            else { return refuse("That code no longer works. Show a new one on Studio Mac") }
            if let pending = control.pendingKey, pending != key {
                control.otherKeyOffered = true
                return result(["already_used": [String: Any]()])
            }
            control.pendingKey = key
            return result(["waiting": [String: Any]()])
        case "control_nonce":
            guard control.key != nil else { return unchecked }
            let nonce = Self.random()
            control.nonces[channel] = nonce
            control.sentNonces.append(nonce)
            return result(["nonce": nonce.base64EncodedString()])
        case "control_check":
            let spent = control.nonces.removeValue(forKey: channel)
            var message = Data("wiffletree-control-v1".utf8)
            for field in [Data("check".utf8), spent ?? Data(), self.id.bytes, device.bytes, Data()] { message += [0, 0, 0, UInt8(field.count)] + field }
            guard let spent, spent == data("nonce"), let key = control.key, let signature = data("signature"),
                  let parsed = try? P256.Signing.ECDSASignature(rawRepresentation: signature),
                  let publicKey = try? P256.Signing.PublicKey(x963Representation: key), publicKey.isValidSignature(parsed, for: message)
            else { return result(["face_id_needed": [String: Any]()]) }
            control.mark = (channel, control.now + FakeControl.life)
            control.token = Self.random()
            control.tokens.append(control.token!)
            return result(checked())
        case "control_resume":
            guard let mark = control.mark, control.now < mark.until, control.key != nil, let token = control.token, data("resume_token") == token
            else { return result(["face_id_needed": [String: Any]()]) }
            control.mark = (channel, mark.until)
            return result(checked())
        case "control_recover":
            guard let key = data("public_key"), let code = control.code, data("code") == code
            else { return refuse("That recovery code doesn't work") }
            control.sentKeys.append(key)
            control.mark = nil
            control.token = nil
            control.key = key
            control.code = nil
            return result(["recovered": ["key_id": KeyID(publicKey: key).hex]])
        case "control_forget":
            guard isChecked else { return unchecked }
            control.key = nil
            control.code = nil
            control.pendingKey = nil
            control.mark = nil
            control.token = nil
            return result([String: Any]())
        default:
            return refuse("Invalid Face ID command")
        }
    }

    private func checked() -> [String: Any] {
        let left = control.mark!.until - control.now
        return ["checked": ["resume_token": control.token!.base64EncodedString(), "ends_in_ms": left.components.seconds * 1000] as [String: Any]]
    }

    private func status(isChecked: Bool) -> [String: Any] {
        var status: [String: Any] = [
            "required": control.required, "available": true, "standing": control.key == nil ? "no_key" : "face_id",
            "key_id": control.key.map { KeyID(publicKey: $0).hex as Any } ?? NSNull(),
            "pending_key_id": control.pendingKey.map { KeyID(publicKey: $0).hex as Any } ?? NSNull(),
            "ends_in_ms": isChecked ? (control.mark!.until - control.now).components.seconds * 1000 as Any : NSNull(),
            "code_made": control.code != nil, "later": 1
        ]
        if control.sendsSwitch {
            status["switch_number"] = control.number
            status["switch_change"] = control.change.map { $0 as Any } ?? NSNull()
        }
        return status
    }

    private func run(_ type: String, _ command: [String: Any], result: (Any) -> String, refuse: (String) -> String) -> String {
        control.ran.append(type)
        let item = command["id"] as? String ?? ""
        switch type {
        case "send":
            control.messages[item] = command["body"] as? String
            return result([
                "sequence": 1, "id": item, "project_id": "p1", "sender": NSNull(), "recipient": "c1", "body": control.messages[item]!,
                "receipt": "delivered", "created_at": 1_795_000_000_000
            ] as [String: Any])
        case "resolve_attention":
            guard control.answers[item] == nil else { return refuse("Request already resolved; stale answer rejected") }
            control.answers[item] = command["answer"] as? String
            return result([
                "id": item, "project_id": "p1", "session_id": "c1", "host": "local", "operation_id": "question:1", "prompt": "?",
                "options": [String](), "answer": control.answers[item]!
            ] as [String: Any])
        case "upload_attachment":
            let upload = command["upload_id"] as! String
            if control.uploads[upload, default: Data()].count == command["offset"] as? Int {
                control.uploads[upload, default: Data()] += Data(base64Encoded: command["bytes"] as! String)!
            }
            return result(["upload_id": upload, "stored": control.uploads[upload, default: Data()].count] as [String: Any])
        default:
            return result([String: Any]())
        }
    }

    private static func random() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }
}
