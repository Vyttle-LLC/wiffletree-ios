import Foundation

/// A note about the whole workspace, in the snapshot. One this client can't read never costs it
/// the snapshot, nor the other notes.
public enum WorkspaceNote: Decodable, Equatable, Sendable {
    /// Something happened to a device's terminals, or to what may use them.
    case terminal(TerminalNote)
    /// Something happened to Face ID for Control.
    case control(ControlNote)
    /// A kind this client does not know, or one oddly told.
    case unknown(String)

    /// The most notes held of a snapshot about terminals, about Face ID, and of any other.
    static let limit = 100

    /// Counted apart, so no number of other notes takes the place of one about a terminal or Face ID.
    static func limited(_ notes: [WorkspaceNote]) -> [WorkspaceNote] {
        var (terminals, controls, others) = (0, 0, 0)
        return notes.filter { note in
            switch note {
            case .terminal:
                terminals += 1
                return terminals <= limit
            case .control:
                controls += 1
                return controls <= limit
            case .unknown:
                others += 1
                return others <= limit
            }
        }
    }

    private enum CodingKeys: String, CodingKey { case note }

    public init(from decoder: any Decoder) {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        let kind = (try? container?.decode(String.self, forKey: .note)) ?? ""
        if kind == "terminal", let note = try? TerminalNote(from: decoder) {
            self = .terminal(note)
        } else if kind == "control", decoder.userInfo[.readsControlNotes] as? Bool == true, let note = try? ControlNote(from: decoder) {
            self = .control(note)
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
        /// What was taken away could not be saved, so it is refused only until the host restarts.
        case notSaved = "not_saved"
        /// So many records, `more`, could not be written.
        case notRecorded = "not_recorded"
        /// Say nothing of what happened: guessing could pass an allowed key off as a terminal opened.
        case unknown

        init(told: String) { self = Kind(rawValue: told) ?? .unknown }
    }

    public let id: String
    /// The device it is about; empty for a network, as its short id is.
    public let deviceName: String
    /// Unix milliseconds.
    public let at: Int64
    /// The device that turned it off.
    public let turnedOffBy: String?
    public var kind = Kind.unknown
    public var shortID = ""
    public var network: String?
    /// For `notAllowed` about more keys and networks than are listed, and for `notRecorded`, how many.
    public var more: Int64?
    public var byShortID: String?
}

extension TerminalNote {
    private enum CodingKeys: String, CodingKey {
        case id, deviceName, at, turnedOffBy, kind, shortID = "shortId", network, more, byShortID = "byShortId"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id).shortened
        deviceName = try container.decode(String.self, forKey: .deviceName).shortened
        at = try container.decode(Int64.self, forKey: .at).boundedTerminalNumber
        turnedOffBy = try container.decodeIfPresent(String.self, forKey: .turnedOffBy)?.shortened
        kind = (try? container.decode(String.self, forKey: .kind)).map(Kind.init(told:)) ?? .unknown
        shortID = try container.decodeIfPresent(String.self, forKey: .shortID)?.shortened ?? ""
        network = try container.decodeIfPresent(String.self, forKey: .network)?.shortened
        more = try container.decodeIfPresent(Int64.self, forKey: .more)?.boundedTerminalNumber
        byShortID = try container.decodeIfPresent(String.self, forKey: .byShortID)?.shortened
    }
}

extension String {
    /// At most as much of a name or id from the host as a row could show.
    var shortened: String { String(String.UnicodeScalarView(unicodeScalars.prefix(256))) }
}
