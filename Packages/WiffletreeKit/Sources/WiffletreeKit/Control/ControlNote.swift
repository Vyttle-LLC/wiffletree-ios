import Foundation

/// A note about Face ID for Control. Only the host itself dismisses it.
public struct ControlNote: Decodable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case recovered
        case keyAllowed = "key_allowed"
        case exempted
        case requiredOff = "required_off"
        /// The host could not read its switch, so Face ID is needed though no one turned it on.
        case switchLost = "switch_lost"
        case notAllowed = "not_allowed"
        case notSaved = "not_saved"
        /// Show nothing.
        case unknown
    }

    public let id: String
    public let kind: Kind
    /// The device it is about, and its short id. Both are empty when it is about no one device.
    public let deviceName: String
    public let shortID: String
    /// Unix milliseconds.
    public let at: Int64
    /// For `notAllowed` about more than are listed, how many.
    public let more: Int64?
}

extension ControlNote {
    private enum CodingKeys: String, CodingKey { case id, kind, deviceName, shortID = "shortId", at, more }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id).shortened
        kind = Kind(rawValue: try container.decode(String.self, forKey: .kind)) ?? .unknown
        deviceName = try container.decode(String.self, forKey: .deviceName).shortened
        shortID = try container.decode(String.self, forKey: .shortID).shortened
        at = try container.decode(Int64.self, forKey: .at).boundedTerminalNumber
        more = try container.decodeIfPresent(Int64.self, forKey: .more)?.boundedTerminalNumber
    }
}
