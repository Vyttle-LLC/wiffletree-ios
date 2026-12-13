import CryptoKit
import Foundation
import LocalAuthentication
import Security
import UIKit
import WiffletreeKit

/// Face ID for Control's keys: in the Secure Enclave, each bound to the faces enrolled when it was
/// made, one item for each key, this device only. Never the pairing key, never Terminal's.
struct EnclaveControlKeyring: ControlKeyring {
    let service: String

    init(service: String = "com.vyttle.wiffletree.control-key") {
        self.service = service
    }

    var isAppActive: Bool {
        get async { await MainActor.run { UIApplication.shared.applicationState == .active } }
    }

    /// Oldest first, by when each was made.
    func keys(for host: KeyID) throws -> [KeyID] {
        try stored(for: host).sorted { $0.made < $1.made }.map(\.id)
    }

    /// Makes a key, keeps it, and tries it against the face. One that fails the try is deleted.
    func make(for host: KeyID) async throws -> Data {
        let context = LAContext()
        guard SecureEnclave.isAvailable,
              context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil),
              context.biometryType == .faceID
        else { throw ControlKeyError.faceIDUnavailable }
        let made: StoredControlKey
        do {
            let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: EnclaveKey.accessControl())
            made = StoredControlKey(
                handle: key.dataRepresentation, publicKey: key.publicKey.x963Representation,
                faces: context.domainState.biometry.stateHash, made: Date())
        } catch {
            throw ControlKeyError.faceIDUnavailable
        }
        try keep(made, for: host)
        do {
            _ = try await sign(Data("wiffletree-control-try".utf8), with: made, reason: "Face ID to set up this key")
        } catch {
            delete(made.id, for: host)
            throw error
        }
        return made.publicKey
    }

    func sign(_ message: Data, with key: KeyID, for host: KeyID, reason: String) async throws -> Data {
        guard let stored = try stored(for: host).first(where: { $0.id == key }) else { throw ControlKeyError.lost }
        return try await sign(message, with: stored, reason: reason)
    }

    func delete(_ key: KeyID, for host: KeyID) {
        SecItemDelete(item(host, key) as CFDictionary)
    }

    /// Whether iOS still gives the key: not when a face was added, Face ID reset or the passcode removed.
    func isUsable(_ key: KeyID, for host: KeyID) -> Bool {
        guard let stored = try? stored(for: host).first(where: { $0.id == key }) else { return false }
        return !stored.isLost
    }

    private func sign(_ message: Data, with key: StoredControlKey, reason: String) async throws -> Data {
        guard !key.isLost else { throw ControlKeyError.lost }
        let prompt = FaceIDPrompt()
        defer { prompt.context.invalidate() }
        do {
            return try await withTaskCancellationHandler {
                try await prompt.ask(reason)
                try Task.checkCancellation()
                return try prompt.sign(message, with: key.handle)
            } onCancel: {
                prompt.context.invalidate()
            }
        } catch is TerminalKeyError {
            throw ControlKeyError.lost
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ControlKeyError(faceID: error)
        }
    }

    private func keep(_ key: StoredControlKey, for host: KeyID) throws {
        guard let data = try? PropertyListEncoder().encode(key) else { throw ControlKeyError.notKept }
        var query = item(host, key.id)
        query[kSecValueData] = data
        query[kSecAttrAccessible] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else { throw ControlKeyError.notKept }
    }

    private func stored(for host: KeyID) throws -> [StoredControlKey] {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecUseDataProtectionKeychain: true,
            kSecMatchLimit: kSecMatchLimitAll,
            kSecReturnAttributes: true,
            kSecReturnData: true,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let items = result as? [[CFString: Any]] else { throw ControlKeyError.unreadable }
        let prefix = "\(host.hex)."
        return items.compactMap { item in
            guard let account = item[kSecAttrAccount] as? String, account.hasPrefix(prefix),
                  let data = item[kSecValueData] as? Data else { return nil }
            return try? PropertyListDecoder().decode(StoredControlKey.self, from: data)
        }
    }

    private func item(_ host: KeyID, _ key: KeyID) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: "\(host.hex).\(key.hex)",
            kSecUseDataProtectionKeychain: true,
        ]
    }
}

/// One Control key as the Keychain holds it: the Enclave's wrapped key, of no use elsewhere.
private struct StoredControlKey: Codable {
    let handle: Data
    let publicKey: Data
    /// The state of Face ID when the key was made, which changes with the faces enrolled.
    let faces: Data?
    let made: Date

    var id: KeyID { KeyID(publicKey: publicKey) }

    var isLost: Bool {
        let context = LAContext()
        var error: NSError?
        if !context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            return error?.code == LAError.biometryNotEnrolled.rawValue || error?.code == LAError.passcodeNotSet.rawValue
        }
        guard let faces, let now = context.domainState.biometry.stateHash else { return false }
        return faces != now
    }
}

/// Holds nothing of the key in what a log or a dump prints.
extension StoredControlKey: CustomStringConvertible, CustomReflectable {
    var description: String { "StoredControlKey" }
    var customMirror: Mirror { Mirror(self, children: []) }
}

/// Why Face ID for Control's key did not sign. Nothing was sent.
enum ControlKeyError: Error, Equatable {
    /// No Secure Enclave or Face ID here, or Wiffletree may not use it.
    case faceIDUnavailable
    case notMatched
    case cancelled
    /// Something took the prompt down, as a call does.
    case interrupted
    case lockedOut
    /// iOS no longer gives the key: a face was added, Face ID reset or the passcode removed.
    case lost
    case notKept
    case unreadable
}

extension ControlKeyError {
    init(faceID error: any Error) {
        self = switch (error as? LAError)?.code {
        case .authenticationFailed, .userFallback: .notMatched
        case .biometryLockout: .lockedOut
        case .biometryNotAvailable: .faceIDUnavailable
        case .biometryNotEnrolled, .passcodeNotSet: .lost
        case .userCancel: .cancelled
        case .systemCancel, .appCancel, .invalidContext, .notInteractive: .interrupted
        default: .notMatched
        }
    }
}
