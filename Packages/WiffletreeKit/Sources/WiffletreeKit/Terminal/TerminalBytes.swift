import Foundation

/// Bytes a terminal types or shows, or a secret that opens one: base64 on the wire, and only a
/// count in any description, so nothing of them reaches a log or an error.
struct TerminalBytes: Codable, Equatable, Sendable {
    let data: Data

    init(_ data: Data) {
        self.data = data
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let data = Data(base64Encoded: try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not base64")
        }
        self.data = data
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(data.base64EncodedString())
    }
}

extension TerminalBytes: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "\(data.count) bytes" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: []) }
}
