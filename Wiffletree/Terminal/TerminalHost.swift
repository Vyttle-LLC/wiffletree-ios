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
    /// The terminal's own answer to something in `output`. Nothing is sent for a replay.
    func answer(_ bytes: Data, to output: TerminalOutput) async
    /// The screen state was dropped: what it was given counts as drawn, and the shell attaches again.
    func startOver() async
    /// Someone came back to the screen: the token or Face ID is to say who, by another attach.
    func attachAnew() async
    /// Whether it is attached, by an attach begun since someone last came back.
    var isLetIn: Bool { get async }
    /// Lets go of the shell without ending it, for good.
    func letGo() async
    func resize(to size: TerminalSize) async
    func drew(upTo offset: UInt64) async
    func reattach() async
    func close() async throws
}

extension TerminalSession: TerminalShell {
    nonisolated var shellEvents: any AsyncSequence<TerminalSession.Event, Never> & Sendable { events }
}

/// Where a shell's output goes: the terminal engine's screen state, kept with the session.
@MainActor
protocol TerminalSurface: AnyObject {
    /// Told in order what each request led to, with the era it was asked in.
    var onOutcome: ((TerminalOutcome, _ era: Int) async -> Void)? { get set }
    /// Told what the engine answers a program that asked to hear of a new size.
    var onAnswer: ((Data) async -> Void)? { get set }
    /// Applies `output` to the screen state, and once it is applied, or the surface was abandoned,
    /// returns what the engine answers to it.
    func feed(_ output: TerminalOutput) async -> Data
    /// Output is missing before the next `feed`.
    func outputWasLost() async
    /// Takes a request, or false when too many wait.
    func ask(_ request: TerminalRequest, era: Int) -> Bool
    /// Lets go of the requests not begun.
    func forgetRequests()
    /// Lets go of the engine for good, whatever it is doing.
    func abandon()
}
