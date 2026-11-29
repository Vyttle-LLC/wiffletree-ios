import CryptoKit
import Foundation
import LocalAuthentication
import Security
import WiffletreeKit

/// Terminal keys in the Secure Enclave, each bound to the faces enrolled when it was made. The
/// Keychain holds only what the Enclave alone can use. There is no other kind of key.
struct EnclaveKeyring: TerminalKeyring {
    let service: String

    init(service: String = "com.vyttle.wiffletree.terminal-key") {
        self.service = service
    }

    /// Asked once: an iPhone does not gain one.
    private static let hasFaceID: Bool = {
        let context = LAContext()
        // The type is known only after this, whatever it answers.
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return context.biometryType == .faceID
    }()

    var hasFaceID: Bool { Self.hasFaceID }

    func make() throws(TerminalKeyError) -> any TerminalKey {
        let context = LAContext()
        guard SecureEnclave.isAvailable,
              context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil),
              context.biometryType == .faceID
        else { throw .faceIDUnavailable }
        do {
            let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: EnclaveKey.accessControl())
            return EnclaveKey(
                handle: key.dataRepresentation, publicKey: key.publicKey.x963Representation,
                faces: context.domainState.biometry.stateHash)
        } catch {
            throw .faceIDUnavailable
        }
    }

    func key(for host: KeyID) -> (any TerminalKey)? {
        var query = item(host)
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? PropertyListDecoder().decode(EnclaveKey.self, from: data)
    }

    func save(_ key: any TerminalKey, for host: KeyID) throws(TerminalKeyError) {
        guard let key = key as? EnclaveKey, let data = try? PropertyListEncoder().encode(key) else { throw .notKept }
        delete(for: host)
        var query = item(host)
        query[kSecValueData] = data
        query[kSecAttrAccessible] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else { throw .notKept }
    }

    func delete(for host: KeyID) {
        SecItemDelete(item(host) as CFDictionary)
    }

    private func item(_ host: KeyID) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: host.hex,
            kSecUseDataProtectionKeychain: true
        ]
    }
}

struct EnclaveKey: TerminalKey, Codable {
    /// The Enclave's wrapped key, of no use outside this device's Enclave.
    fileprivate let handle: Data
    let publicKey: Data
    /// The state of Face ID when the key was made, which changes with the faces enrolled.
    fileprivate let faces: Data?

    /// Face ID as enrolled now, with no passcode in its place, while the iPhone is unlocked.
    static func accessControl() throws -> SecAccessControl {
        guard let control = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], nil)
        else { throw TerminalKeyError.faceIDUnavailable }
        return control
    }

    var isLost: Bool {
        let context = LAContext()
        var error: NSError?
        if !context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            return error?.code == LAError.biometryNotEnrolled.rawValue || error?.code == LAError.passcodeNotSet.rawValue
        }
        guard let faces, let now = context.domainState.biometry.stateHash else { return false }
        return faces != now
    }

    /// Asks with a context of its own, so one match signs one message.
    func sign(_ message: Data, reason: String) async throws(TerminalKeyError) -> Data {
        guard !isLost else { throw .lost }
        let prompt = FaceIDPrompt()
        defer { prompt.context.invalidate() }
        do {
            return try await withTaskCancellationHandler {
                try await prompt.ask(reason)
                try Task.checkCancellation()
                return try prompt.sign(message, with: handle)
            } onCancel: {
                prompt.context.invalidate()
            }
        } catch let error as TerminalKeyError {
            throw error
        } catch {
            throw TerminalKeyError(faceID: error)
        }
    }
}

/// Holds nothing of the key in what a log or a dump prints.
extension EnclaveKey: CustomStringConvertible, CustomReflectable {
    var description: String { "EnclaveKey" }
    var customMirror: Mirror { Mirror(self, children: []) }
}

/// One Face ID prompt, and the one signature it allows.
private struct FaceIDPrompt: @unchecked Sendable {
    // Invalidated from whichever thread cancels, which LAContext allows.
    let context = LAContext()

    init() {
        // No button that leads to the passcode.
        context.localizedFallbackTitle = ""
    }

    func ask(_ reason: String) async throws {
        let control = try EnclaveKey.accessControl()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            context.evaluateAccessControl(control, operation: .useKeySign, localizedReason: reason) { matched, error in
                if matched {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? LAError(.authenticationFailed))
                }
            }
        }
    }

    /// Asks nothing more: a key the match does not open is one the faces no longer fit.
    func sign(_ message: Data, with handle: Data) throws(TerminalKeyError) -> Data {
        context.interactionNotAllowed = true
        do {
            let key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: handle, authenticationContext: context)
            return try key.signature(for: message).rawRepresentation
        } catch {
            throw .lost
        }
    }
}

extension TerminalKeyError {
    /// What Face ID said.
    init(faceID error: any Error) {
        self = switch (error as? LAError)?.code {
        case .authenticationFailed, .userFallback: .notMatched
        case .biometryLockout: .lockedOut
        case .biometryNotAvailable: .faceIDUnavailable
        case .biometryNotEnrolled, .passcodeNotSet: .lost
        case .notInteractive: .noScreen
        case .userCancel, .systemCancel, .appCancel, .invalidContext: .cancelled
        default: error is CancellationError ? .cancelled : .notMatched
        }
    }
}
