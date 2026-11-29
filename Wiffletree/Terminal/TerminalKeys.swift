import Foundation
import WiffletreeKit

/// This iPhone's terminal key for one host. Every signature asks for Face ID.
protocol TerminalKey: Sendable {
    /// SEC1 uncompressed, 65 bytes.
    var publicKey: Data { get }
    /// Whether the faces enrolled in iOS changed since it was made, so it can sign no more.
    var isLost: Bool { get }
    /// An ECDSA P-256 SHA-256 signature, raw `r ‖ s`. Cancelling the task takes Face ID down.
    func sign(_ message: Data, reason: String) async throws(TerminalKeyError) -> Data
}

extension TerminalKey {
    var id: KeyID { KeyID(publicKey: publicKey) }
}

/// Where the terminal keys live: one for each host, on this device only.
protocol TerminalKeyring: Sendable {
    /// Whether this iPhone is one with Face ID, set up or not.
    var hasFaceID: Bool { get }
    /// A new key, kept nowhere until `save`.
    func make() throws(TerminalKeyError) -> any TerminalKey
    func key(for host: KeyID) -> (any TerminalKey)?
    func save(_ key: any TerminalKey, for host: KeyID) throws(TerminalKeyError)
    func delete(for host: KeyID)
}

/// Why a terminal key could not be made, kept or used.
enum TerminalKeyError: Error, Equatable {
    /// No Secure Enclave or no Face ID here, or the app may not use it.
    case faceIDUnavailable
    case notMatched
    case cancelled
    case lockedOut
    /// The faces changed, or the key is gone: Terminal has to be set up again.
    case lost
    /// No terminal screen shows, so nothing may ask for Face ID.
    case noScreen
    case notKept
}

extension TerminalKeyError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .faceIDUnavailable: "Terminal needs Face ID. Turn it on for Wiffletree in this iPhone’s Settings."
        case .notMatched: "Face ID didn’t match."
        case .cancelled: "Face ID was cancelled."
        case .lockedOut: "Face ID is locked. Unlock this iPhone with its passcode, then try again."
        case .lost: "Face ID changed on this iPhone. Set up Terminal again."
        case .noScreen: "Open Terminal to use Face ID."
        case .notKept: "This iPhone couldn’t keep the key. Try again."
        }
    }
}
