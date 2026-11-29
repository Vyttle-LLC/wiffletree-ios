import Foundation

/// A note about the whole workspace, in the snapshot. One this client can't read never costs it
/// the snapshot, nor the other notes.
public enum WorkspaceNote: Decodable, Equatable, Sendable {
    /// A terminal was opened from a device, or one was turned off from another.
    case terminal(TerminalNote)
    /// A kind this client does not know, or one oddly told.
    case unknown(String)

    private enum CodingKeys: String, CodingKey { case note }

    public init(from decoder: any Decoder) {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        let kind = (try? container?.decode(String.self, forKey: .note)) ?? ""
        if kind == "terminal", let note = try? TerminalNote(from: decoder) {
            self = .terminal(note)
        } else {
            self = .unknown(kind)
        }
    }
}

public struct TerminalNote: Decodable, Equatable, Identifiable, Sendable {
    public let id: String
    public let deviceName: String
    /// Unix milliseconds.
    public let at: Int64
    /// The device that turned it off; nil when the note is of a terminal opened.
    public let turnedOffBy: String?
    /// What it tells of. Its values are not settled: show nothing for one not known.
    public var kind: String?
}

extension TerminalNote {
    private enum CodingKeys: String, CodingKey { case id, deviceName, at, turnedOffBy, kind }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        deviceName = try container.decode(String.self, forKey: .deviceName)
        at = try container.decode(Int64.self, forKey: .at)
        turnedOffBy = try container.decodeIfPresent(String.self, forKey: .turnedOffBy)
        kind = try? container.decode(String.self, forKey: .kind)
    }
}
