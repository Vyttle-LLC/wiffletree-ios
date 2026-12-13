import Foundation

/// A command of Face ID for Control. Only `HostSession.controlRequest` sends one.
protocol ControlCommand: HostCommand {}

struct ControlStatusCommand: ControlCommand {
    typealias Reply = ControlStatus
    static let type = "control_status"
}

/// What a host says of Face ID for Control, for this device only.
public struct ControlStatus: Decodable, Equatable, Sendable {
    public enum Standing: String, Sendable {
        /// This device's key is in force.
        case faceID = "face_id"
        case noKey = "no_key"
        /// The human at the host exempted this device.
        case notRequired = "not_required"
        /// One this client does not know yet.
        case unknown
    }

    /// Whether the host requires Face ID for Control.
    public let required: Bool
    /// The number and change id of the host's switch. 0 and nil while the host has none.
    public let switchNumber: UInt64
    public let switchChange: String?
    /// Whether this build of the host sets Face ID up.
    public let available: Bool
    public let standing: Standing
    /// The key in force, never the pending one.
    public let keyID: KeyID?
    /// The key of the request that waits for the human at the host. It may not be this device's
    /// own: `ControlSetup.vouch` compares it.
    public let pendingKeyID: KeyID?
    /// What is left of this connection's check; nil when it is not checked.
    public let endsIn: Duration?
    /// Whether an unused recovery code is stored for this device's key in force.
    public let codeMade: Bool

    private enum CodingKeys: String, CodingKey {
        case required, switchNumber, switchChange, available, standing, keyID = "keyId", pendingKeyID = "pendingKeyId"
        case endsInMs, codeMade
    }
}

extension ControlStatus {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        required = try container.decode(Bool.self, forKey: .required)
        // A host from before the switch sends neither.
        switchNumber = try container.decodeIfPresent(UInt64.self, forKey: .switchNumber) ?? 0
        let change = try container.decodeIfPresent(String.self, forKey: .switchChange)
        switchChange = switchNumber == 0 ? nil : change
        available = try container.decode(Bool.self, forKey: .available)
        standing = Standing(rawValue: try container.decode(String.self, forKey: .standing)) ?? .unknown
        keyID = try container.decodeIfPresent(KeyID.self, forKey: .keyID)
        pendingKeyID = try container.decodeIfPresent(KeyID.self, forKey: .pendingKeyID)
        endsIn = try container.decodeIfPresent(Int64.self, forKey: .endsInMs).map(Duration.ofCheck)
        codeMade = try container.decode(Bool.self, forKey: .codeMade)
        if let change, Data(hex: change)?.count != 16 {
            throw DecodingError.dataCorruptedError(forKey: .switchChange, in: container, debugDescription: "Not a change id")
        }
    }
}

extension Duration {
    /// What is left of a check, which no host makes longer than 5 minutes.
    static func ofCheck(milliseconds: Int64) -> Duration { .milliseconds(min(max(milliseconds, 0), 300_000)) }
}

/// Asks the human at the host to let this device use Control with a key, proving the scan of the
/// code the host shows. A key in force stays so until the new one is allowed.
struct ControlEnrollCommand: ControlCommand {
    enum Reply: Decodable, Sendable {
        case waiting
        case alreadyUsed

        private enum CodingKeys: String, CodingKey { case waiting, alreadyUsed }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            // First, so the host is never said to have this key in doubt.
            if container.contains(.alreadyUsed) {
                self = .alreadyUsed
            } else if container.contains(.waiting) {
                self = .waiting
            } else {
                throw DecodingError.keyNotFound(CodingKeys.waiting, .init(codingPath: decoder.codingPath, debugDescription: "No known result"))
            }
        }
    }

    static let type = "control_enroll"
    /// SEC1 uncompressed, 65 bytes.
    let publicKey: TerminalBytes
    let proof: TerminalBytes
}

struct ControlNonceCommand: ControlCommand {
    struct Reply: Decodable, Sendable {
        let nonce: TerminalBytes

        private enum CodingKeys: String, CodingKey { case nonce }

        init(from decoder: any Decoder) throws {
            nonce = try decoder.container(keyedBy: CodingKeys.self).decodeTerminalSecret(forKey: .nonce)
        }
    }
    static let type = "control_nonce"
}

/// How a host answered a check or a resume.
enum ControlChecked: Decodable, Sendable {
    case checked(token: TerminalBytes, endsIn: Duration)
    case faceIDNeeded

    private enum CodingKeys: String, CodingKey { case checked, faceIdNeeded }
    private enum CheckedKeys: String, CodingKey { case resumeToken, endsInMs }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard !container.contains(.faceIdNeeded) else {
            self = .faceIDNeeded
            return
        }
        let checked = try container.nestedContainer(keyedBy: CheckedKeys.self, forKey: .checked)
        self = .checked(
            token: try checked.decodeTerminalSecret(forKey: .resumeToken),
            endsIn: .ofCheck(milliseconds: try checked.decode(Int64.self, forKey: .endsInMs)))
    }
}

struct ControlCheckCommand: ControlCommand {
    typealias Reply = ControlChecked
    static let type = "control_check"
    let nonce: TerminalBytes
    let signature: TerminalBytes
}

struct ControlResumeCommand: ControlCommand {
    typealias Reply = ControlChecked
    static let type = "control_resume"
    let resumeToken: TerminalBytes
}

/// Replaces the key in force with a new one, spending the recovery code.
struct ControlRecoverCommand: ControlCommand {
    struct Recovered: Decodable, Sendable {}
    struct Reply: Decodable, Sendable {
        let recovered: Recovered
    }
    static let type = "control_recover"
    let code: TerminalBytes
    let publicKey: TerminalBytes
}

/// Forgets this device's key, recovery code and request. Needs a check, even while the switch is off.
struct ControlForgetCommand: ControlCommand {
    /// `{}`, and nothing else.
    struct Reply: Decodable, Sendable {
        private struct AnyKey: CodingKey {
            let stringValue: String
            let intValue: Int? = nil
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        init(from decoder: any Decoder) throws {
            guard try decoder.container(keyedBy: AnyKey.self).allKeys.isEmpty else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not an empty reply"))
            }
        }
    }
    static let type = "control_forget"
}
