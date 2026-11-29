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
}
