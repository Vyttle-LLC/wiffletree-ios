import Foundation

/// What a terminal printed: at most 64 KiB of raw bytes.
public struct TerminalOutput: Decodable, Equatable, Sendable {
    public let terminalID: String
    /// Where the first byte is, counted from the session's start.
    public let offset: UInt64
    public let bytes: TerminalBytes

    public init(terminalID: String, offset: UInt64, bytes: TerminalBytes) {
        self.terminalID = terminalID
        self.offset = offset
        self.bytes = bytes
    }

    /// Where the byte after the last is: what to say was drawn once these bytes are.
    public var end: UInt64 { offset &+ UInt64(bytes.data.count) }

    private enum CodingKeys: String, CodingKey { case terminalID = "terminalId", offset, bytes }
}

/// A terminal ended, or went to another connection.
public struct TerminalClosed: Decodable, Equatable, Sendable {
    public enum Reason: String, Decodable, Sendable {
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

        public init(from decoder: any Decoder) throws {
            self = Reason(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    public let terminalID: String
    public let reason: Reason
    public let exitStatus: Int?

    public init(terminalID: String, reason: Reason, exitStatus: Int? = nil) {
        self.terminalID = terminalID
        self.reason = reason
        self.exitStatus = exitStatus
    }

    private enum CodingKeys: String, CodingKey { case terminalID = "terminalId", reason, exitStatus }
}

/// What the host sends unasked to the connection attached to a terminal.
public enum TerminalMessage: Equatable, Sendable {
    case output(TerminalOutput)
    case closed(TerminalClosed)

    var terminalID: String {
        switch self {
        case .output(let output): output.terminalID
        case .closed(let closed): closed.terminalID
        }
    }
}
