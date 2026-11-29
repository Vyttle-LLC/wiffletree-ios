import Foundation
import WiffletreeKit

/// Whether a screen that may ask for Face ID, the terminal's or setup's, shows in an active app.
@MainActor
final class TerminalPromptGate {
    private var asking: [UUID: Task<Data, any Error>] = [:]

    private(set) var isOpen = false
    /// Why the last signature asked for here was not made; the session says only that it was not.
    var lastError: TerminalKeyError?

    func open() {
        isOpen = true
    }

    /// Lets no new prompt show, and leaves one that shows: Face ID's own sheet makes the app inactive.
    func pause() {
        isOpen = false
    }

    /// Takes down the prompts that are showing: whoever comes back must ask for them.
    func close() {
        isOpen = false
        asking.values.forEach { $0.cancel() }
    }

    /// Runs `sign` if the gate is open, until `close()`.
    func ask(_ sign: @escaping @Sendable () async throws -> Data) async throws -> Data {
        lastError = nil
        guard isOpen else {
            lastError = .noScreen
            throw TerminalKeyError.noScreen
        }
        let id = UUID()
        let task = Task { try await sign() }
        asking[id] = task
        defer { asking[id] = nil }
        do {
            return try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        } catch {
            // Taken down with the screen: the next screen asks again by itself.
            lastError = task.isCancelled ? .noScreen : error as? TerminalKeyError
            throw lastError ?? error
        }
    }
}

/// Signs with this iPhone's key for a host, asking for Face ID only while a terminal shows.
struct FaceIDSigner: TerminalSigner {
    let keyring: any TerminalKeyring
    let host: KeyID
    let hostName: String
    let gate: TerminalPromptGate

    func sign(_ message: Data) async throws -> Data {
        try await gate.ask {
            guard let key = keyring.key(for: host) else { throw TerminalKeyError.lost }
            return try await key.sign(message, reason: "Open Terminal on \(hostName)")
        }
    }
}
