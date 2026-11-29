import Foundation

/// What a terminal printed: at most 64 KiB of raw bytes.
public struct TerminalOutput: Equatable, Sendable {
    /// Where the first byte is, counted from the session's start.
    public let offset: UInt64
    let bytes: TerminalBytes
    /// Printed before the attach that gave it: draw it and answer nothing in it, with no reply to
    /// a query, no bell and no title. The program that printed it has moved on.
    public internal(set) var isReplay = false

    public var data: Data { bytes.data }
    /// Where the byte after the last is: what to say was drawn once these bytes are.
    public var end: UInt64 { offset &+ UInt64(bytes.data.count) }
}

/// Why a terminal ended, or left this connection.
public enum TerminalEndReason: String, Sendable {
    /// The shell ended by itself.
    case exited
    /// The device closed it.
    case closed
    /// Stopped on the host, or from another device.
    case stopped
    case revoked
    case awayTooLong = "away_too_long"
    case hostQuit = "host_quit"
    /// Another connection attached to it; the session lives on there.
    case takenOver = "taken_over"
    /// A reason this client does not know yet, or that the host no longer remembers: "The
    /// terminal ended".
    case unknown
}

struct TerminalOutputMessage: Decodable, Equatable, Sendable {
    let terminalID: String
    let offset: UInt64
    let bytes: TerminalBytes

    var output: TerminalOutput { TerminalOutput(offset: offset, bytes: bytes) }

    private enum CodingKeys: String, CodingKey { case terminalID = "terminalId", offset, bytes }

    /// The most one may carry.
    static let pieceLimit = 64 * 1024
}

extension TerminalOutputMessage {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        terminalID = try container.decode(String.self, forKey: .terminalID)
        offset = try container.decodeTerminalNumber(forKey: .offset)
        bytes = try container.decode(TerminalBytes.self, forKey: .bytes)
        guard bytes.data.count <= Self.pieceLimit, offset + UInt64(bytes.data.count) < terminalNumberLimit else {
            throw DecodingError.dataCorruptedError(forKey: .bytes, in: container, debugDescription: "Too much output at once")
        }
    }
}

/// How a terminal ended, in `terminal_closed` and in the answer to an attach.
struct TerminalEnd: Decodable, Equatable, Sendable {
    let reason: TerminalEndReason
    let exitStatus: Int?

    private enum CodingKeys: String, CodingKey { case reason, exitStatus }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // An ending is an ending, however oddly told.
        reason = (try? container.decode(String.self, forKey: .reason)).flatMap(TerminalEndReason.init) ?? .unknown
        exitStatus = reason == .exited ? try? container.decode(Int.self, forKey: .exitStatus) : nil
    }
}

struct TerminalClosedMessage: Decodable, Equatable, Sendable {
    let terminalID: String
    let end: TerminalEnd

    private enum CodingKeys: String, CodingKey { case terminalID = "terminalId" }

    init(from decoder: any Decoder) throws {
        terminalID = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .terminalID)
        end = try TerminalEnd(from: decoder)
    }
}

/// What the host sends unasked to the connection attached to a terminal.
enum TerminalMessage: Equatable, Sendable {
    case output(TerminalOutputMessage)
    case closed(TerminalClosedMessage)

    var terminalID: String {
        switch self {
        case .output(let message): message.terminalID
        case .closed(let message): message.terminalID
        }
    }
}
