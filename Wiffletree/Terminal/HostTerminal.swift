import CryptoKit
import Foundation
import Observation
import WiffletreeKit

/// Terminal on one host as its screens see it: whether it is set up here, and the shells this
/// iPhone has open. The access, the keys and the session stay inside.
@MainActor
@Observable
final class HostTerminal {
    enum Setup: Equatable {
        /// The host has not said yet.
        case unknown
        case off
        /// A request waits for the human at the host. `hasOurKey` only when the host said so to
        /// this process, just now.
        case waiting(hasOurKey: Bool)
        /// The code was used with another key: decline on the host.
        case alreadyUsed
        case on(KeyID)
        /// Allowed, but the faces changed, so this iPhone can't sign.
        case keyLost
    }

    enum SetUpResult: Equatable {
        case asked
        case alreadyUsed
        case failed(String)
    }

    let hostName: String
    private(set) var status: TerminalStatus?
    private(set) var screen: TerminalScreenModel?
    private var answer: Answer?
    /// Read from the Keychain on each refresh, so drawing a row reads nothing.
    private var key: (id: KeyID, isLost: Bool)?

    /// What the host answered this process's enrolment, and when.
    private struct Answer {
        let enrollment: TerminalEnrollment
        let at: Date
    }

    /// The host forgets a request after this long without an answer.
    static let requestLifetime: TimeInterval = 10 * 60

    @ObservationIgnored private let hostID: KeyID
    @ObservationIgnored private let host: any TerminalHost
    @ObservationIgnored private let keyring: any TerminalKeyring
    @ObservationIgnored private let memory: TerminalMemory
    @ObservationIgnored private let deviceID: () -> KeyID?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let makeSurface: (@MainActor () -> any TerminalSurface)?
    /// Counts what changes the setup, so a status asked for before it is dropped.
    @ObservationIgnored private var changes = 0

    init(
        hostID: KeyID,
        hostName: String,
        host: any TerminalHost,
        keyring: any TerminalKeyring,
        memory: TerminalMemory,
        deviceID: @escaping () -> KeyID?,
        now: @escaping () -> Date = Date.init,
        makeSurface: (@MainActor () -> any TerminalSurface)? = nil
    ) {
        self.hostID = hostID
        self.hostName = hostName
        self.host = host
        self.keyring = keyring
        self.memory = memory
        self.deviceID = deviceID
        self.now = now
        self.makeSurface = makeSurface
    }

    var setup: Setup {
        guard let status else { return .unknown }
        if let answer, now().timeIntervalSince(answer.at) < Self.requestLifetime {
            switch answer.enrollment {
            case .waiting: if status.pending { return .waiting(hasOurKey: true) }
            case .alreadyUsed: return .alreadyUsed
            case .refused: break
            }
        }
        if status.enabled, let enrolled = status.keyID, key?.id == enrolled {
            return key?.isLost == true ? .keyLost : .on(enrolled)
        }
        return status.pending ? .waiting(hasOurKey: false) : .off
    }

    /// Shells this iPhone has open on the host.
    var sessions: [TerminalSummary] { status?.sessions ?? [] }

    /// Nothing opens without a view to draw it.
    var canOpen: Bool {
        guard case .on = setup else { return false }
        return makeSurface != nil
    }

    // MARK: - What the host says

    /// Asks the host again. First tells it of a turning off it could not be told at the time.
    func refresh() async {
        do {
            try await forgetIfOwed()
            let before = changes
            let status = try await host.status()
            guard before == changes else { return }
            key = keyring.key(for: hostID).map { ($0.id, $0.isLost) }
            if !status.pending, case .waiting? = answer?.enrollment { answer = nil }
            self.status = status
        } catch {
            // Off the host there is nothing new to say; the connection's own row says why.
        }
    }

    /// The connection dropped, so what the host answered over it is no longer fresh.
    func disconnected() {
        if case .waiting? = answer?.enrollment { answer = nil }
    }

    // MARK: - Setting up and turning off

    /// Refuses a code for something else, before a key is made or Face ID is asked.
    func check(scanned: String) async throws {
        try await host.check(scanned: scanned)
    }

    /// Makes a Face ID key, tries it once here, and asks the host to allow it, proving the scan.
    func setUp(scanned: String) async -> SetUpResult {
        do {
            try await forgetIfOwed()
            let key = try keyring.make()
            try await Self.tryOut(key, reason: "Set up Terminal on \(hostName)")
            let enrollment = try await host.enroll(scanned: scanned, publicKey: key.publicKey)
            switch enrollment {
            case .waiting:
                try keyring.save(key, for: hostID)
                changed(answer: enrollment)
                await refresh()
                return .asked
            case .alreadyUsed:
                changed(answer: enrollment)
                await refresh()
                return .alreadyUsed
            case .refused(let words):
                return .failed(words)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Signs throwaway bytes, so a Face ID that does not work is found before anyone allows the
    /// key. It is told to no one.
    private static func tryOut(_ key: any TerminalKey, reason: String) async throws {
        let message = Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })
        let signature = try await key.sign(message, reason: reason)
        guard let publicKey = try? P256.Signing.PublicKey(x963Representation: key.publicKey),
              let signature = try? P256.Signing.ECDSASignature(rawRepresentation: signature),
              publicKey.isValidSignature(signature, for: message)
        else { throw TerminalKeyError.notKept }
    }

    /// Deletes the key here at once, and tells the host now or when it is next connected.
    func turnOff() async {
        keyring.delete(for: hostID)
        memory.setOwesForget(true, hostID)
        screen?.leave()
        screen = nil
        key = nil
        changed(answer: nil)
        await refresh()
    }

    private func forgetIfOwed() async throws {
        guard memory.owesForget(hostID) else { return }
        try await host.forget()
        memory.setOwesForget(false, hostID)
        changes += 1
    }

    private func changed(answer: TerminalEnrollment?) {
        changes += 1
        self.answer = answer.map { Answer(enrollment: $0, at: now()) }
    }

    /// The host was removed from this iPhone.
    func removed() {
        keyring.delete(for: hostID)
        memory.setOwesForget(false, hostID)
        screen?.leave()
        screen = nil
    }

    // MARK: - Other devices

    /// Every device's Terminal, this iPhone last.
    func devices() async throws -> (others: [TerminalDevice], own: TerminalDevice?) {
        let devices = try await host.devices()
        let own = deviceID()
        return (devices.filter { $0.deviceID != own }, devices.first { $0.deviceID == own })
    }

    func turnOff(_ device: TerminalDevice) async throws {
        try await host.turnOff(device: device.deviceID)
    }

    func stop(_ session: TerminalSummary, of device: TerminalDevice) async throws {
        try await host.stop(session.terminalID, of: device.deviceID)
    }

    // MARK: - The terminal

    /// The terminal's screen: the one being shown or left open, or a new one. Nil without a view
    /// to draw it.
    func openScreen() -> TerminalScreenModel? {
        if let screen { return screen }
        guard let makeSurface else { return nil }
        let gate = TerminalPromptGate()
        let model = TerminalScreenModel(
            hostName: hostName,
            host: host,
            signer: FaceIDSigner(keyring: keyring, host: hostID, hostName: hostName, gate: gate),
            gate: gate,
            makeSurface: makeSurface,
            now: now
        )
        screen = model
        return model
    }

    /// The screen closed. An ended terminal's scrollback goes with it.
    func closedScreen() {
        guard let screen else { return }
        screen.hide()
        if !screen.holdsShell { self.screen = nil }
    }
}

/// What Terminal remembers between launches: nothing secret, typed or shown.
struct TerminalMemory: @unchecked Sendable {
    // UserDefaults is thread-safe.
    private let defaults: UserDefaults

    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Whether Terminal was turned off here and the host has not been told.
    func owesForget(_ host: KeyID) -> Bool {
        owed.contains(host.hex)
    }

    func setOwesForget(_ owes: Bool, _ host: KeyID) {
        var owed = owed
        if owes { owed.insert(host.hex) } else { owed.remove(host.hex) }
        defaults.set(Array(owed), forKey: Self.key)
    }

    private var owed: Set<String> { Set(defaults.stringArray(forKey: Self.key) ?? []) }
    private static let key = "terminalForgetOwed"
}
