import Foundation

/// A note about the whole workspace, in the snapshot. One this client can't read never costs it
/// the snapshot, nor the other notes.
public enum WorkspaceNote: Decodable, Equatable, Sendable {
    /// Something happened to a device's terminals, or to what may use them.
    case terminal(TerminalNote)
    /// A kind this client does not know, or one oddly told.
    case unknown(String)

    /// The most notes held of a snapshot.
    static let limit = 100

    private enum CodingKeys: String, CodingKey { case note }

    public init(from decoder: any Decoder) {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        let kind = (try? container?.decode(String.self, forKey: .note)) ?? ""
        if kind == "terminal", let note = try? TerminalNote(from: decoder) {
            self = .terminal(note)
        } else {
            self = .unknown(kind.shortened)
        }
    }
}

public struct TerminalNote: Decodable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case opened
        case turnedOff = "turned_off"
        case keyAllowed = "key_allowed"
        case networkAdded = "network_added"
        /// The host found a key or network that was not allowed there.
        case notAllowed = "not_allowed"
        /// Show nothing for it: guessing could pass an allowed key off as a terminal opened.
        case unknown
    }

    public let id: String
    public let deviceName: String
    /// Unix milliseconds.
    public let at: Int64
    /// The device that turned it off.
    public let turnedOffBy: String?
    public var kind = Kind.unknown
}

extension TerminalNote {
    private enum CodingKeys: String, CodingKey { case id, deviceName, at, turnedOffBy, kind }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id).shortened
        deviceName = try container.decode(String.self, forKey: .deviceName).shortened
        at = min(max(try container.decode(Int64.self, forKey: .at), 0), (1 << 53) - 1)
        turnedOffBy = try container.decodeIfPresent(String.self, forKey: .turnedOffBy)?.shortened
        kind = (try? container.decode(String.self, forKey: .kind)).flatMap(Kind.init) ?? .unknown
    }
}

extension String {
    /// At most as much of a name or id from the host as a row could show.
    var shortened: String { String(String.UnicodeScalarView(unicodeScalars.prefix(256))) }
}
