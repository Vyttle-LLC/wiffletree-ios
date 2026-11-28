import Foundation

/// What a terminal printed: at most 64 KiB of raw bytes.
public struct TerminalOutput: Equatable, Sendable {
    /// Where the first byte is, counted from the session's start.
    public let offset: UInt64
    let bytes: TerminalBytes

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
    case stoppedOnMac = "stopped_on_mac"
    case revoked
    case awayTooLong = "away_too_long"
    case appClosed = "app_closed"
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
}

struct TerminalClosedMessage: Decodable, Equatable, Sendable {
    let terminalID: String
    let reason: TerminalEndReason
    let exitStatus: Int?

    private enum CodingKeys: String, CodingKey { case terminalID = "terminalId", reason, exitStatus }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        terminalID = try container.decode(String.self, forKey: .terminalID)
        reason = TerminalEndReason(rawValue: try container.decode(String.self, forKey: .reason)) ?? .unknown
        exitStatus = try container.decodeIfPresent(Int.self, forKey: .exitStatus)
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
