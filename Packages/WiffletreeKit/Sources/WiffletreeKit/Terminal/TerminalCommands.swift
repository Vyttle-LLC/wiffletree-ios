import Foundation

/// A terminal command, sent only to a host that offers the `terminal` capability.
public protocol TerminalCommand: HostCommand {}

// MARK: - Setting up

/// Whether this device may use terminals, and those it has open.
public struct TerminalStatusCommand: TerminalCommand {
    public typealias Reply = TerminalStatus
    public static let type = "terminal_status"
    public init() {}
}

public struct TerminalStatus: Decodable, Equatable, Sendable {
    public struct Session: Decodable, Equatable, Sendable {
        public let terminalID: String
        /// Unix milliseconds.
        public let openedAt: Int64
        /// Whether a connection is attached to it.
        public let attached: Bool
        /// When it ends unless a connection attaches, in Unix milliseconds.
        public let endsAt: Int64?

        private enum CodingKeys: String, CodingKey { case terminalID = "terminalId", openedAt, attached, endsAt }
    }

    /// Whether this device's Terminal switch is on.
    public let enabled: Bool
    /// Whether a request to use a key waits for the human at the host.
    public let pending: Bool
    public let keyID: KeyID?
    /// Whether the Wiffletree app is open on the host, which opening and attaching need.
    public let appOpen: Bool
    public let sessions: [Session]

    private enum CodingKeys: String, CodingKey { case enabled, pending, keyID = "keyId", appOpen, sessions }
}

/// Asks the human at the host to let this device use terminals with a key. It replaces the
/// device's earlier request; a key already enrolled stays in force until the new one is allowed.
public struct TerminalEnrollCommand: TerminalCommand {
    public struct Reply: Decodable, Equatable, Sendable {
        public let keyID: KeyID
        private enum CodingKeys: String, CodingKey { case keyID = "keyId" }
    }

    public static let type = "terminal_enroll"
    public let publicKey: TerminalBytes

    /// - Parameter publicKey: SEC1 uncompressed, 65 bytes.
    public init(publicKey: Data) {
        self.publicKey = TerminalBytes(publicKey)
    }
}

/// Forgets this device's key and request, turns its switch off and ends its terminals.
public struct TerminalForgetCommand: TerminalCommand {
    public typealias Reply = NoReply
    public static let type = "terminal_forget"
    public init() {}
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
    }
    static let type = "terminal_nonce"
}

struct TerminalOpenCommand: TerminalCommand {
    struct Reply: Decodable, Sendable {
        let terminalID: String
        let resumeToken: TerminalBytes
        private enum CodingKeys: String, CodingKey { case terminalID = "terminalId", resumeToken }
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

    struct Reply: Decodable, Sendable {
        /// Where replay starts: later than asked when output was lost.
        let from: UInt64
        let nextInput: UInt64
        let resumeToken: TerminalBytes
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

struct TerminalInputCommand: TerminalCommand {
    struct Reply: Decodable, Sendable {
        let nextInput: UInt64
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

/// The host's refusals the client acts on, in the contract's words.
enum TerminalRefusal {
    /// The signature, nonce or resume token is wrong, spent or expired.
    static let faceIDNeeded = ConnectionError.commandFailed("Face ID is needed again")
    static let ended = ConnectionError.commandFailed("That terminal has ended")
}
