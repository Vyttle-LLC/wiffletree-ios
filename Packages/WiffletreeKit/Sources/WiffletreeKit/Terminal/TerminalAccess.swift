import Foundation
import Synchronization

/// The only way to a host's terminals. Give it to the host's connections as they are made, and
/// to the terminal's own screens; a `HostConnection` does not lead to it. It holds no
/// token or signer, and a session only for as long as something else does.
public final class TerminalAccess: Sendable {
    private enum Host {
        case notConnected
        case remote(RemoteHostConnection)
        case demo
    }

    private let host: Mutex<Host>
    private let sessions = TerminalSessions()

    /// Reaches nothing until a `RemoteHostConnection` is made with it, then the latest one.
    public convenience init() {
        self.init(.notConnected)
    }

    private init(_ host: Host) {
        self.host = Mutex(host)
    }

    /// The demo host's terminals, which it refuses.
    public static func demo() -> TerminalAccess {
        TerminalAccess(.demo)
    }

    func run(over connection: RemoteHostConnection) {
        host.withLock { $0 = .remote(connection) }
    }

    /// Whether this device may use terminals, and those it has open.
    public func status() async throws -> TerminalStatus {
        try await connection().terminalLink().terminalRequest(TerminalStatusCommand())
    }

    /// Throws when what was scanned is not a code for setting Terminal up on this host and device,
    /// so nothing is made or asked for it. Nothing is sent.
    public func check(scanned: String) async throws {
        let code = try TerminalSetupCode(scanned: scanned)
        let link = try await connection().terminalLink()
        try code.check(hostID: link.hostID, deviceID: link.deviceID)
    }

    /// Asks the human at the host to let this device use terminals with a key, proving the scan of
    /// the code the host shows. A code for another host or device throws, and nothing is sent. A
    /// key already enrolled stays in force until the new one is allowed.
    ///
    /// - Parameters:
    ///   - scanned: The text of the QR code as the camera read it, never pasted or typed.
    ///   - publicKey: SEC1 uncompressed, 65 bytes.
    public func enroll(scanned: String, publicKey: Data) async throws -> TerminalEnrollment {
        let code = try TerminalSetupCode(scanned: scanned)
        let link = try await connection().terminalLink()
        try code.check(hostID: link.hostID, deviceID: link.deviceID)
        let command = TerminalEnrollCommand(publicKey: TerminalBytes(publicKey), proof: TerminalBytes(code.proof(publicKey: publicKey)))
        do throws(ConnectionError) {
            switch try await link.terminalRequest(command) {
            case .waiting: return .waiting
            case .alreadyUsed: return .alreadyUsed
            }
        } catch .commandFailed(let words) {
            return .refused(words)
        }
    }

    /// Forgets this device's key and request, turns its switch off and ends its terminals.
    public func forget() async throws {
        _ = try await connection().terminalLink().terminalRequest(TerminalForgetCommand())
    }

    /// Every device's Terminal switch and open terminals.
    public func devices() async throws -> [TerminalDevice] {
        try await connection().terminalLink().terminalRequest(TerminalDevicesCommand()).devices
    }

    /// Turns a device's Terminal off: forgets its key and request and ends its terminals.
    public func turnOff(device: KeyID) async throws {
        _ = try await connection().terminalLink().terminalRequest(TerminalTurnOffCommand(deviceID: device, terminalID: nil))
    }

    /// Ends one of a device's terminals.
    public func stop(_ terminalID: String, of device: KeyID) async throws {
        _ = try await connection().terminalLink().terminalRequest(TerminalTurnOffCommand(deviceID: device, terminalID: terminalID))
    }

    /// Opens a new shell, asking the signer once. Throws the signer's error, a
    /// `TerminalError`, or the host's refusal. A network not allowed asks the signer nothing.
    public func open(signer: any TerminalSigner, size: TerminalSize) async throws -> TerminalSession {
        try await TerminalSession.open(on: connection(), signer: signer, size: size, in: sessions)
    }

    /// A shell this device left open, such as one `status` names after the app was killed. It
    /// attaches once connected, asking the signer, and shows what the host still has. A shell already
    /// driven here, by `open` or `attach`, keeps its one session, which is returned as it is, for a new reader
    /// of its events to read on.
    public func attach(to id: String, signer: any TerminalSigner, size: TerminalSize) throws -> TerminalSession {
        let connection = try connection()
        return sessions.session(of: id, on: connection) {
            TerminalSession.attach(to: id, on: connection, signer: signer, size: size, in: sessions)
        }
    }

    private func connection() throws(ConnectionError) -> RemoteHostConnection {
        try host.withLock { host throws(ConnectionError) in
            switch host {
            case .notConnected: throw .notConnected
            case .demo: throw DemoHostConnection.notAvailable
            case .remote(let connection): connection
            }
        }
    }
}
