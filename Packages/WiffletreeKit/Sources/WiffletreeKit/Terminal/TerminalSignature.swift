import Foundation

/// Signs with this device's terminal key: in the app, a Secure Enclave key that asks for Face ID.
public protocol TerminalSigner: Sendable {
    /// An ECDSA P-256 SHA-256 signature of `message`, raw `r ‖ s`: 64 bytes.
    func sign(_ message: Data) async throws -> Data
}

/// The Face ID signature that opens or attaches to a terminal.
public enum TerminalSignature {
    public enum Action: String, Sendable {
        case open, attach
    }

    /// What the terminal key signs: a label, then the action, the host's nonce, the host's and the
    /// device's ids as raw bytes and the terminal's id, each behind its length as 4 bytes
    /// big-endian. `terminalID` is empty for `open`.
    public static func message(action: Action, nonce: Data, hostID: KeyID, deviceID: KeyID, terminalID: String = "") -> Data {
        var message = Data("wiffletree-terminal-v1".utf8)
        for field in [Data(action.rawValue.utf8), nonce, hostID.bytes, deviceID.bytes, Data(terminalID.utf8)] {
            message.appendWithLength(field)
        }
        return message
    }
}

extension KeyID {
    /// A terminal key's id as the iPhone and the host both show it, such as `3f2a·91c0`.
    public var terminalKeyName: String {
        "\(hex.prefix(4))·\(hex.dropFirst(4).prefix(4))"
    }
}
