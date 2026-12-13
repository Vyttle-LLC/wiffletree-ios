import CryptoKit
import Foundation

/// The signature that checks a connection: Face ID for Control.
enum ControlSignature {
    /// What the Control key signs: a label, then the action, the host's nonce, the host's and the
    /// device's ids as raw bytes and an empty field, each behind its length as 4 bytes big-endian.
    static func message(nonce: Data, hostID: KeyID, deviceID: KeyID) -> Data {
        .framed("wiffletree-control-v1", [Data("check".utf8), nonce, hostID.bytes, deviceID.bytes, Data()])
    }
}

/// The QR code a host shows to set Face ID for Control up on one device:
/// `{"control_secret": "<base64>", "host_id": "<hex>", "device_id": "<hex>"}`. The secret is used
/// for one proof and kept nowhere.
struct ControlSetupCode {
    static let secretLength = 16

    private let secret: TerminalBytes
    let hostID: KeyID
    let deviceID: KeyID

    init(scanned text: String) throws(ControlError) {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: Data(text.utf8)),
              wire.secret.data.count == Self.secretLength,
              let hostID = KeyID(hex: wire.hostID), let deviceID = KeyID(hex: wire.deviceID)
        else { throw .notASetupCode }
        secret = wire.secret
        self.hostID = hostID
        self.deviceID = deviceID
    }

    /// Refuses a code for another host or device, before anything is made or sent.
    func check(hostID: KeyID, deviceID: KeyID) throws(ControlError) {
        guard self.hostID == hostID else { throw .setupCodeForAnotherHost }
        guard self.deviceID == deviceID else { throw .setupCodeForAnotherDevice }
    }

    /// Proves the scan of this code to the host: HMAC-SHA256 under its secret.
    func proof(publicKey: Data) -> Data {
        let message = Self.message(publicKey: publicKey, hostID: hostID, deviceID: deviceID)
        return Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: secret.data)))
    }

    /// What the proof covers: a label, then the Control key and the host's and the device's ids as
    /// raw bytes, each behind its length as 4 bytes big-endian.
    static func message(publicKey: Data, hostID: KeyID, deviceID: KeyID) -> Data {
        .framed("wiffletree-control-enroll-v1", [publicKey, hostID.bytes, deviceID.bytes])
    }

    private struct Wire: Decodable {
        let secret: TerminalBytes
        let hostID: String
        let deviceID: String

        enum CodingKeys: String, CodingKey { case secret = "control_secret", hostID = "host_id", deviceID = "device_id" }
    }
}

/// A recovery code as a person types it: 26 characters of 5 bits each, the last two bits zero.
struct ControlRecoveryCode {
    let bytes: TerminalBytes

    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ".utf8)
    private static let length = 26

    /// Takes any case, spaces and hyphens, `O` for `0` and `I` or `L` for `1`, and nothing else.
    init(typed text: String) throws(ControlError) {
        var digits: [UInt8] = []
        for character in text.utf8 where character != UInt8(ascii: " ") && character != UInt8(ascii: "-") {
            guard digits.count < Self.length, let digit = Self.digit(character) else { throw .notARecoveryCode }
            digits.append(digit)
        }
        guard digits.count == Self.length else { throw .notARecoveryCode }
        // Its form is right, so it is told as a wrong code is.
        guard digits[Self.length - 1] & 0b11 == 0 else { throw .wrongRecoveryCode }
        var bytes = Data()
        var (bits, count) = (UInt16(0), 0)
        for digit in digits {
            bits = bits << 5 | UInt16(digit)
            count += 5
            guard count >= 8 else { continue }
            count -= 8
            bytes.append(UInt8(truncatingIfNeeded: bits >> count))
        }
        self.bytes = TerminalBytes(bytes)
    }

    private static func digit(_ character: UInt8) -> UInt8? {
        let isLower = (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(character)
        let upper = isLower ? character - 32 : character
        return switch upper {
        case UInt8(ascii: "O"): 0
        case UInt8(ascii: "I"), UInt8(ascii: "L"): 1
        default: alphabet.firstIndex(of: upper).map(UInt8.init)
        }
    }
}

/// Why Face ID for Control did not go on, when the host gave no words for it.
public enum ControlError: Error, Equatable, Sendable {
    /// What was scanned is not a code for setting Face ID for Control up.
    case notASetupCode
    case setupCodeForAnotherHost
    case setupCodeForAnotherDevice
    /// What was typed is not a recovery code. Nothing was made or sent.
    case notARecoveryCode
    /// What was typed has a recovery code's form, and no code has its last two bits. Nothing was
    /// made or sent.
    case wrongRecoveryCode
    /// The key the host has for this device is not on it, so Face ID was not asked.
    case keyNotHere
    /// Another setup, recovery or forgetting of this host's key still runs. Nothing was made or sent.
    case keyChangeRunning
}

extension ControlError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .notASetupCode: "That isn't a code for setting up Face ID for Control."
        case .setupCodeForAnotherHost: "That code is for another Mac."
        case .setupCodeForAnotherDevice: "That code is for another device."
        case .notARecoveryCode: "That isn't a recovery code."
        case .wrongRecoveryCode: "That recovery code doesn't work"
        case .keyNotHere: "This iPhone doesn't have the key the Mac expects."
        case .keyChangeRunning: "The last change of this iPhone's key is still finishing. Try again in a moment."
        }
    }
}
