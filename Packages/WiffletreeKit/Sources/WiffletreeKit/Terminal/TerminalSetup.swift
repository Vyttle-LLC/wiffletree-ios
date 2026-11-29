import CryptoKit
import Foundation

/// How a host answered a request to let this device use terminals with a key.
public enum TerminalEnrollment: Equatable, Sendable {
    /// The host has this device's key, and its human may allow it. Only now may the phone say so.
    case waiting
    /// The scanned code was already used with another key: the human should decline on the host.
    case alreadyUsed
    /// The host refused, in its words: the code is wrong, used up or too old.
    case refused(String)
}

/// The QR code a host shows to set Terminal up on one device:
/// `{"terminal_secret": "<base64>", "host_id": "<hex>", "device_id": "<hex>"}`. The secret is used
/// for one proof and kept nowhere.
struct TerminalSetupCode {
    static let secretLength = 16

    private let secret: TerminalBytes
    let hostID: KeyID
    let deviceID: KeyID

    init(scanned text: String) throws(TerminalError) {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: Data(text.utf8)),
              wire.secret.data.count == Self.secretLength,
              let hostID = KeyID(hex: wire.hostID), let deviceID = KeyID(hex: wire.deviceID)
        else { throw .notASetupCode }
        secret = wire.secret
        self.hostID = hostID
        self.deviceID = deviceID
    }

    /// Refuses a code for another host or device, before anything is sent.
    func check(hostID: KeyID, deviceID: KeyID) throws(TerminalError) {
        guard self.hostID == hostID else { throw .setupCodeForAnotherHost }
        guard self.deviceID == deviceID else { throw .setupCodeForAnotherDevice }
    }

    /// Proves the scan of this code to the host: HMAC-SHA256 under its secret.
    func proof(publicKey: Data) -> Data {
        let message = Self.message(publicKey: publicKey, hostID: hostID, deviceID: deviceID)
        return Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: secret.data)))
    }

    /// What the proof covers: a label, then the terminal key and the host's and the device's ids
    /// as raw bytes, each behind its length as 4 bytes big-endian.
    static func message(publicKey: Data, hostID: KeyID, deviceID: KeyID) -> Data {
        var message = Data("wiffletree-terminal-enroll-v1".utf8)
        for field in [publicKey, hostID.bytes, deviceID.bytes] { message.appendWithLength(field) }
        return message
    }

    private struct Wire: Decodable {
        let secret: TerminalBytes
        let hostID: String
        let deviceID: String

        enum CodingKeys: String, CodingKey { case secret = "terminal_secret", hostID = "host_id", deviceID = "device_id" }
    }
}
