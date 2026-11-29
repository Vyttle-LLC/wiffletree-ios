import Foundation

/// A terminal command. Only `HostSession.terminalRequest` sends one.
protocol TerminalCommand: HostCommand {}

// MARK: - Setting up

/// Whether this device may use terminals, and those it has open.
struct TerminalStatusCommand: TerminalCommand {
    typealias Reply = TerminalStatus
    static let type = "terminal_status"
}

/// An open terminal.
public struct TerminalSummary: Decodable, Equatable, Sendable {
    public let terminalID: String
    /// Unix milliseconds.
    public let openedAt: Int64
    /// Whether a connection is attached to it.
    public let attached: Bool
    /// When it ends unless a connection attaches, in Unix milliseconds.
    public let endsAt: Int64?

    private enum CodingKeys: String, CodingKey { case terminalID = "terminalId", openedAt, attached, endsAt }
}

public struct TerminalStatus: Decodable, Equatable, Sendable {
    /// Whether this device's Terminal switch is on.
    public let enabled: Bool
    /// The key of this device's request that waits for the human at the host, if there is one. It
    /// may not be this device's own key: compare it whole before saying the host has that.
    public let pendingKeyID: KeyID?
    /// The enrolled key in force, never the pending one.
    public let keyID: KeyID?
    /// Whether this connection comes from a network the host allows terminals from.
    public let networkAllowed: Bool
    public let sessions: [TerminalSummary]

    /// Far more than a host allows a device.
    static let sessionLimit = 16

    private enum CodingKeys: String, CodingKey {
        case enabled, pendingKeyID = "pendingKeyId", keyID = "keyId", networkAllowed, sessions
    }
}

extension TerminalSummary {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        terminalID = try container.decode(String.self, forKey: .terminalID)
        openedAt = try container.decode(Int64.self, forKey: .openedAt).boundedTerminalNumber
        attached = try container.decode(Bool.self, forKey: .attached)
        endsAt = try container.decodeIfPresent(Int64.self, forKey: .endsAt)?.boundedTerminalNumber
        guard terminalID.utf8.count <= 128 else {
            throw DecodingError.dataCorruptedError(forKey: .terminalID, in: container, debugDescription: "Too long an id")
        }
    }
}

extension TerminalStatus {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decode(Bool.self, forKey: .enabled)
        pendingKeyID = try container.decodeIfPresent(KeyID.self, forKey: .pendingKeyID)
        keyID = try container.decodeIfPresent(KeyID.self, forKey: .keyID)
        networkAllowed = try container.decode(Bool.self, forKey: .networkAllowed)
        sessions = Array(try container.decode([TerminalSummary].self, forKey: .sessions).prefix(Self.sessionLimit))
    }
}

/// Asks the human at the host to let this device use terminals with a key, proving the scan of the
/// code the host shows. A key already enrolled stays in force until the new one is allowed.
struct TerminalEnrollCommand: TerminalCommand {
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

    static let type = "terminal_enroll"
    /// SEC1 uncompressed, 65 bytes.
    let publicKey: TerminalBytes
    let proof: TerminalBytes
}

/// Forgets this device's key and request, turns its switch off and ends its terminals.
struct TerminalForgetCommand: TerminalCommand {
    typealias Reply = NoReply
    static let type = "terminal_forget"
}

// MARK: - Cutting a device off

/// Every device's terminals.
struct TerminalDevicesCommand: TerminalCommand {
    struct Reply: Decodable, Sendable {
        let devices: [TerminalDevice]

        private enum CodingKeys: String, CodingKey { case devices }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            devices = Array(try container.decode([TerminalDevice].self, forKey: .devices).prefix(deviceLimit))
        }
    }
    static let type = "terminal_devices"
    /// Far more than anyone pairs.
    static let deviceLimit = 256
}

extension TerminalDevice {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        deviceID = try container.decode(KeyID.self, forKey: .deviceID)
        name = try container.decode(String.self, forKey: .name).shortened
        enabled = try container.decode(Bool.self, forKey: .enabled)
        sessions = Array(try container.decode([TerminalSummary].self, forKey: .sessions).prefix(TerminalStatus.sessionLimit))
    }
}

/// A device paired with the host, and its open terminals.
public struct TerminalDevice: Decodable, Equatable, Sendable {
    public let deviceID: KeyID
    public let name: String
    /// Whether its Terminal switch is on.
    public let enabled: Bool
    public let sessions: [TerminalSummary]

    private enum CodingKeys: String, CodingKey { case deviceID = "deviceId", name, enabled, sessions }
}

/// Ends a device's terminal or, with none named, turns its Terminal off.
struct TerminalTurnOffCommand: TerminalCommand {
    typealias Reply = NoReply
    static let type = "terminal_turn_off"
    let deviceID: KeyID
    let terminalID: String?

    private enum CodingKeys: String, CodingKey { case deviceID = "deviceId", terminalID = "terminalId" }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(deviceID, forKey: .deviceID)
        // Null, not absent, when it is the whole device.
        try container.encode(terminalID, forKey: .terminalID)
    }
}

// MARK: - A session, which `TerminalSession` drives

/// How many columns and rows the view shows, each 1 to 1000 as the host accepts.
public struct TerminalSize: Equatable, Sendable {
    public let cols: Int
    public let rows: Int

    public init(cols: Int, rows: Int) {
        self.cols = min(max(cols, 1), 1000)
        self.rows = min(max(rows, 1), 1000)
    }
}

/// A nonce to sign, good for one attempt on this connection within 60 seconds.
struct TerminalNonceCommand: TerminalCommand {
    struct Reply: Decodable, Sendable {
        let nonce: TerminalBytes

        private enum CodingKeys: String, CodingKey { case nonce }

        init(from decoder: any Decoder) throws {
            nonce = try decoder.container(keyedBy: CodingKeys.self).decodeTerminalSecret(forKey: .nonce)
        }
    }
    static let type = "terminal_nonce"
}

struct TerminalOpenCommand: TerminalCommand {
    struct Opened: Decodable, Sendable {
        let terminalID: String
        let resumeToken: TerminalBytes
        private enum CodingKeys: String, CodingKey { case terminalID = "terminalId", resumeToken }
    }

    enum Reply: Decodable, Sendable {
        case opened(Opened)
        case faceIDNeeded

        private enum CodingKeys: String, CodingKey { case opened, faceIdNeeded }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if container.contains(.faceIdNeeded) {
                self = .faceIDNeeded
            } else {
                self = .opened(try container.decode(Opened.self, forKey: .opened))
            }
        }
    }

    static let type = "terminal_open"
    let nonce: TerminalBytes
    let signature: TerminalBytes
    let cols: Int
    let rows: Int
}

/// Attaches this connection, with either a resume token or a nonce and its signature.
struct TerminalAttachCommand: TerminalCommand {
    enum Proof: Sendable {
        case token(TerminalBytes)
        case signature(TerminalBytes, nonce: TerminalBytes)
    }

    struct Attached: Decodable, Sendable {
        /// Where replay starts: later than asked when output was lost.
        let from: UInt64
        /// Where the session's output ended when the attach was answered. What is below is a replay.
        let to: UInt64
        let nextInput: UInt64
        let resumeToken: TerminalBytes
    }

    enum Reply: Decodable, Sendable {
        case attached(Attached)
        case ended(TerminalEnd)
        case faceIDNeeded

        private enum CodingKeys: String, CodingKey { case attached, ended, faceIdNeeded }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if container.contains(.faceIdNeeded) {
                self = .faceIDNeeded
            } else if container.contains(.ended) {
                self = .ended(try container.decode(TerminalEnd.self, forKey: .ended))
            } else {
                self = .attached(try container.decode(Attached.self, forKey: .attached))
            }
        }
    }

    static let type = "terminal_attach"
    let terminalID: String
    let from: UInt64
    let size: TerminalSize
    let proof: Proof

    private enum CodingKeys: String, CodingKey { case terminalID = "terminalId", from, cols, rows, nonce, signature, resumeToken }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(terminalID, forKey: .terminalID)
        try container.encode(from, forKey: .from)
        try container.encode(size.cols, forKey: .cols)
        try container.encode(size.rows, forKey: .rows)
        switch proof {
        case .token(let token):
            try container.encode(token, forKey: .resumeToken)
        case .signature(let signature, let nonce):
            try container.encode(nonce, forKey: .nonce)
            try container.encode(signature, forKey: .signature)
        }
    }
}

extension TerminalOpenCommand.Opened {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        terminalID = try container.decode(String.self, forKey: .terminalID)
        resumeToken = try container.decodeTerminalSecret(forKey: .resumeToken)
        guard terminalID.utf8.count <= 128 else {
            throw DecodingError.dataCorruptedError(forKey: .terminalID, in: container, debugDescription: "Too long an id")
        }
    }
}

extension TerminalAttachCommand.Attached {
    private enum CodingKeys: String, CodingKey { case from, to, nextInput, resumeToken }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        from = try container.decodeTerminalNumber(forKey: .from)
        to = try container.decodeTerminalNumber(forKey: .to)
        nextInput = try container.decodeTerminalNumber(forKey: .nextInput)
        resumeToken = try container.decodeTerminalSecret(forKey: .resumeToken)
        guard from <= to else {
            throw DecodingError.dataCorruptedError(forKey: .to, in: container, debugDescription: "The replay ends before it begins")
        }
    }
}

/// The host has no offset, sequence number or time at or above this.
let terminalNumberLimit: UInt64 = 1 << 53

extension Int64 {
    /// Kept where a date can be, since screens reckon with times.
    var boundedTerminalNumber: Int64 { Swift.min(Swift.max(self, 0), Int64(terminalNumberLimit) - 1) }
}

extension KeyedDecodingContainer {
    /// An offset or sequence number.
    func decodeTerminalNumber(forKey key: Key) throws -> UInt64 {
        let number = try decode(UInt64.self, forKey: key)
        guard number < terminalNumberLimit else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "Too large a number")
        }
        return number
    }

    /// A nonce or token, which the host makes 32 bytes long: no more is held or signed.
    func decodeTerminalSecret(forKey key: Key) throws -> TerminalBytes {
        let secret = try decode(TerminalBytes.self, forKey: key)
        guard secret.data.count == 32 else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "Not a secret's length")
        }
        return secret
    }
}

struct TerminalInputCommand: TerminalCommand {
    struct Reply: Decodable, Sendable {
        let nextInput: UInt64
        /// The host had no room for it, and applied nothing.
        let full: Bool

        private enum CodingKeys: String, CodingKey { case nextInput, full }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            nextInput = try container.decodeTerminalNumber(forKey: .nextInput)
            full = try container.decode(Bool.self, forKey: .full)
        }
    }
    static let type = "terminal_input"
    let terminalID: String
    let seq: UInt64
    let bytes: TerminalBytes

    private enum CodingKeys: String, CodingKey { case terminalID = "terminalId", seq, bytes }
}

struct TerminalResizeCommand: TerminalCommand {
    typealias Reply = NoReply
    static let type = "terminal_resize"
    let terminalID: String
    let cols: Int
    let rows: Int

    private enum CodingKeys: String, CodingKey { case terminalID = "terminalId", cols, rows }
}

/// Tells the host how much was drawn, so it goes on reading the shell's output.
struct TerminalAckCommand: TerminalCommand {
    typealias Reply = NoReply
    static let type = "terminal_ack"
    let terminalID: String
    let offset: UInt64

    private enum CodingKeys: String, CodingKey { case terminalID = "terminalId", offset }
}

struct TerminalCloseCommand: TerminalCommand {
    typealias Reply = NoReply
    static let type = "terminal_close"
    let terminalID: String

    private enum CodingKeys: String, CodingKey { case terminalID = "terminalId" }
}

/// Why a terminal was not set up, did not open, attach or take input, when the host gave no words for it.
public enum TerminalError: Error, Equatable, Sendable {
    /// The host did not accept the signature.
    case faceIDNeeded
    /// The host allows no terminal from this network, so Face ID was not asked.
    case networkNotAllowed
    /// As much as may wait for the host already does; none of it was taken.
    case inputFull
    /// Nothing is typed while the terminal is not attached; none of it was taken.
    case notAttached
    /// What was scanned is not a code for setting Terminal up.
    case notASetupCode
    case setupCodeForAnotherHost
    case setupCodeForAnotherDevice
}

extension TerminalError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .faceIDNeeded: "Face ID is needed again."
        case .networkNotAllowed: "Connect to your VPN to use Terminal."
        case .inputFull: "The terminal isn't taking any more input yet."
        case .notAttached: "The terminal isn't connected, so that wasn't typed."
        case .notASetupCode: "That isn't a code for setting up Terminal."
        case .setupCodeForAnotherHost: "That code is for another Mac."
        case .setupCodeForAnotherDevice: "That code is for another device."
        }
    }
}
