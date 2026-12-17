import Foundation

// The host protocol of `docs/host-protocol.md` after the challenge: `Hello`, requests matched to
// responses by id, and events. Field names are snake_case on the wire; `HostJSON` converts them.

enum HostJSON {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }()

    static let decoder = makeDecoder()

    /// For what comes over a connection that offers Face ID for Control: only its notes about that are read.
    static let controlDecoder: JSONDecoder = {
        let decoder = makeDecoder()
        decoder.userInfo[.readsControlNotes] = true
        return decoder
    }()

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }
}

extension CodingUserInfoKey {
    static let readsControlNotes = CodingUserInfoKey(rawValue: "readsControlNotes")!
}

/// The protocol version this client speaks; the host accepts its own and the one before.
let hostProtocolVersion = 2

struct HelloLine: Encodable {
    struct Hello: Encodable {
        struct Client: Encodable {
            let name: String
            let kind: String
        }
        let protocols: [Int]
        let appVersion: String
        let client: Client
        let capabilities: [String]
    }
    let hello: Hello

    /// - Parameter listsControl: Asks for the notes about Face ID for Control too.
    init(appVersion: String, listsControl: Bool = false) {
        hello = Hello(
            protocols: [hostProtocolVersion, hostProtocolVersion],
            appVersion: appVersion,
            client: .init(name: "Wiffletree for iPhone", kind: "iphone"),
            // Asks for what an older client could not read: the notes about terminals and Face ID,
            // and council members, method skills and the Council row.
            capabilities: listsControl ? ["terminal", "control-check", "councils"] : ["terminal", "councils"]
        )
    }
}

/// `{"welcome": {...}}` or `{"refused": {...}}`.
struct HelloAnswer: Decodable {
    struct Refusal: Decodable {
        let hostVersion: String
    }
    let welcome: Welcome?
    let refused: Refusal?
}

/// The host's welcome: the protocol every later request uses, and what the host supports.
struct Welcome: Decodable {
    let `protocol`: Int
    let capabilities: [String]
}

/// Where a subscriber is in the host's event stream.
public struct Cursor: Codable, Equatable, Sendable {
    public let epoch: String
    /// Grows by one per event within an epoch.
    public let seq: UInt64

    public init(epoch: String, seq: UInt64) {
        self.epoch = epoch
        self.seq = seq
    }
}

/// An event from the host: what to fetch again. Events never carry workspace state.
public struct HostEvent: Decodable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Reload the snapshot.
        case state
        /// Fetch these sessions' steps.
        case steps(sessions: [String])
        /// Fetch progress.
        case progress
        /// Fetch usage and quotas.
        case usage
        /// How many things need the human: Inbox items and workspace notes.
        case attention(count: Int)
        /// Terminals changed, raising Inbox notes of these kinds. Only a client with the app's
        /// credential is sent it.
        case terminal(noted: [TerminalNote.Kind] = [])
        /// Events were lost: take a fresh snapshot, then continue.
        case resync
        /// A kind this client does not know yet.
        case unknown(String)
    }

    public let cursor: Cursor
    public let kind: Kind

    public init(cursor: Cursor, kind: Kind) {
        self.cursor = cursor
        self.kind = kind
    }

    private enum CodingKeys: String, CodingKey { case cursor, kind, sessions, count, noted }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cursor = try container.decode(Cursor.self, forKey: .cursor)
        kind = switch try container.decode(String.self, forKey: .kind) {
        case "state": .state
        case "steps": .steps(sessions: try container.decode([String].self, forKey: .sessions))
        case "progress": .progress
        case "usage": .usage
        case "attention": .attention(count: try container.decode(Int.self, forKey: .count))
        // Read leniently: an event that fails to decode would end the stream of all of them.
        case "terminal":
            .terminal(noted: ((try? container.decode([String].self, forKey: .noted)) ?? [])
                .prefix(WorkspaceNote.limit).map(TerminalNote.Kind.init(told:)))
        case "resync": .resync
        case let other: .unknown(other)
        }
    }
}

/// A command of the host protocol, encoded as its fields beside `"type"`, with the type of its
/// reply's `result`.
public protocol HostCommand: Encodable, Sendable {
    associatedtype Reply: Decodable & Sendable
    /// The command's `type`, such as `snapshot`.
    static var type: String { get }
}

/// The reply of a command the host answers with nothing.
public struct NoReply: Decodable, Equatable, Sendable {
    public init() {}
    public init(from decoder: any Decoder) throws {}
}

struct RequestLine<Command: HostCommand>: Encodable {
    let version: Int
    let id: String
    let command: Command
    /// Read once, so what is checked is what is sent.
    let type = Command.type

    private enum CodingKeys: String, CodingKey { case version, id, command }
    private enum TypeKey: String, CodingKey { case type }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(id, forKey: .id)
        let commandEncoder = container.superEncoder(forKey: .command)
        try command.encode(to: commandEncoder)
        // Last, so no field of the command can pass for its type.
        var typeContainer = commandEncoder.container(keyedBy: TypeKey.self)
        try typeContainer.encode(type, forKey: .type)
    }
}

/// What a frame from the host is: a response by `id`, an event, or a terminal's message.
struct InboundFrame: Decodable {
    let id: String?
    /// A refusal's code, read leniently: one oddly told must not cost the reply.
    struct Code: Decodable {
        let known: RefusalCode?

        init(from decoder: any Decoder) throws {
            known = (try? decoder.singleValueContainer().decode(String.self)).flatMap(RefusalCode.init)
        }
    }

    let error: String?
    var code: Code?
    let event: HostEvent?
    let terminalOutput: TerminalOutputMessage?
    let terminalClosed: TerminalClosedMessage?

    var terminalMessage: TerminalMessage? {
        terminalOutput.map(TerminalMessage.output) ?? terminalClosed.map(TerminalMessage.closed)
    }
}

/// A response's `result`, as the command's reply type.
struct ResultBox<Reply: Decodable>: Decodable {
    let result: Reply?
}
