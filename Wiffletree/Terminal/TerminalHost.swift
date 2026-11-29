import Foundation
import WiffletreeKit

/// A host's terminals as the app uses them, so tests can stand in for `TerminalAccess`.
protocol TerminalHost: Sendable {
    func status() async throws -> TerminalStatus
    func check(scanned: String) async throws
    func enroll(scanned: String, publicKey: Data) async throws -> TerminalEnrollment
    func forget() async throws
    func devices() async throws -> [TerminalDevice]
    func turnOff(device: KeyID) async throws
    func stop(_ terminalID: String, of device: KeyID) async throws
    func openShell(signer: any TerminalSigner, size: TerminalSize) async throws -> any TerminalShell
    func attachShell(to id: String, signer: any TerminalSigner, size: TerminalSize) throws -> any TerminalShell
}

extension TerminalAccess: TerminalHost {
    func openShell(signer: any TerminalSigner, size: TerminalSize) async throws -> any TerminalShell {
        try await open(signer: signer, size: size)
    }

    func attachShell(to id: String, signer: any TerminalSigner, size: TerminalSize) throws -> any TerminalShell {
        try attach(to: id, signer: signer, size: size)
    }
}

/// One shell, as the screen's model drives it.
protocol TerminalShell: Sendable {
    var id: String { get }
    /// Outlasts its reader: read it from one cancellable task at a time.
    var shellEvents: any AsyncSequence<TerminalSession.Event, Never> & Sendable { get }
    func send(_ bytes: Data) async throws
    func resize(to size: TerminalSize) async
    func drew(upTo offset: UInt64) async
    func reattach() async
    func close() async throws
}

extension TerminalSession: TerminalShell {
    nonisolated var shellEvents: any AsyncSequence<TerminalSession.Event, Never> & Sendable { events }
}

/// Where a shell's output goes: the terminal engine's screen state, kept with the session.
protocol TerminalSurface: AnyObject, Sendable {
    /// Applies `output` to the screen state, and returns once it is applied. A replay rings no
    /// bell, sets no title and is answered by nothing.
    func feed(_ output: TerminalOutput) async
    /// Output is missing before the next `feed`.
    func outputWasLost() async
}
