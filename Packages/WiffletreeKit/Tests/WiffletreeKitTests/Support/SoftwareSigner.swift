import CryptoKit
import Foundation
import Synchronization
import WiffletreeKit

/// A terminal key in software, counting how often it was asked to sign.
final class SoftwareSigner: TerminalSigner {
    struct Cancelled: Error {}

    private let key = P256.Signing.PrivateKey()
    private let state = Mutex((messages: [Data](), cancels: false, before: nil as (@Sendable () async -> Void)?))

    var publicKey: Data { key.publicKey.x963Representation }
    var messages: [Data] { state.withLock { $0.messages } }

    /// Fails as when the human cancels Face ID.
    func cancel(_ cancels: Bool) {
        state.withLock { $0.cancels = cancels }
    }

    /// What happens while the human is asked.
    func whileAsking(_ work: (@Sendable () async -> Void)?) {
        state.withLock { $0.before = work }
    }

    func sign(_ message: Data) async throws -> Data {
        let (cancels, before) = state.withLock { state in
            state.messages.append(message)
            return (state.cancels, state.before)
        }
        await before?()
        if cancels { throw Cancelled() }
        return try key.signature(for: message).rawRepresentation
    }
}
