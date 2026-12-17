import CryptoKit
import Foundation

/// The cryptography of pairing and of the `/v1` challenge, as `docs/remote-protocol.md` in the
/// host repository specifies it. The iPhone pairs only by the `qr` method, so SPAKE2 is absent.
public enum Pairing {
    /// Which side computes a confirmation or proof.
    public enum Side: Sendable {
        case device, host

        var label: Data {
            switch self {
            case .device: Data("device".utf8)
            case .host: Data("host".utf8)
            }
        }
    }

    /// The longest device name a host keeps, in Unicode scalars, as the host counts them.
    public static let maxDeviceNameLength = 100

    /// A device's name as both sides put it in the transcript: trimmed of Unicode white space,
    /// cut to `maxDeviceNameLength` scalars, then trimmed again where the cut ended. The host's
    /// Rust `trim` and `chars` leave such a name as it is, so normalising twice changes nothing.
    public static func deviceName(_ name: String) -> String {
        let scalars = name.unicodeScalars
        guard let first = scalars.firstIndex(where: { !$0.properties.isWhitespace }) else { return "" }
        let cut = scalars[first...].prefix(maxDeviceNameLength)
        let last = cut.lastIndex(where: { !$0.properties.isWhitespace })!
        return String(String.UnicodeScalarView(cut[...last]))
    }

    /// What the confirmations cover: a label, then the host's public key as the device saw it,
    /// the device's public key, the device's name (normalised here) and the host's name, each
    /// behind its length as 4 bytes big-endian.
    public static func transcript(hostKey: Data, deviceKey: Data, deviceName: String, hostName: String) -> Data {
        .framed("wiffletree-pair-v1", [hostKey, deviceKey, Data(Self.deviceName(deviceName).utf8), Data(hostName.utf8)])
    }

    /// HMAC-SHA256 under `key` over the side's label and the transcript. The `qr` method keys it
    /// with the QR code's one-time secret, giving the device's proof and the host's confirmation.
    public static func confirmation(key: Data, side: Side, transcript: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: side.label + transcript, using: SymmetricKey(data: key)))
    }

    /// Checks a confirmation in time that does not depend on where it differs.
    public static func confirms(_ given: Data, key: Data, side: Side, transcript: Data) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(given, authenticating: side.label + transcript, using: SymmetricKey(data: key))
    }

    /// What a device signs on `/v1`: a label, the host's challenge, and the host's and the
    /// device's ids as raw bytes.
    public static func challengeMessage(challenge: Data, hostID: KeyID, deviceID: KeyID) -> Data {
        Data("wiffletree-challenge-v1".utf8) + challenge + hostID.bytes + deviceID.bytes
    }
}

extension Data {
    /// The label's bytes, then each field behind its length as 4 bytes big-endian: what each signed
    /// or proved message is. The label has no length before it, so labels must differ early.
    static func framed(_ label: String, _ fields: [Data]) -> Data {
        var message = Data(label.utf8)
        for field in fields { message.appendWithLength(field) }
        return message
    }

    /// Appends `field` behind its length as 4 bytes big-endian, as signed messages hold fields.
    private mutating func appendWithLength(_ field: Data) {
        Swift.withUnsafeBytes(of: UInt32(field.count).bigEndian) { append(contentsOf: $0) }
        append(field)
    }
}
