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
        /// The host has not said yet, or not lately enough to vouch for a request that waits.
        case unknown
        case off
        /// A request waits for the human at the host, and the host just said it is this iPhone's
        /// key or another's. Only a kept key, which the host answered `waiting`, can be ours.
        case waiting(hasOurKey: Bool)
        /// The code was used with another key: decline on the host.
        case alreadyUsed
        case on(KeyID)
        /// Allowed, but the faces changed, so this iPhone can't sign.
        case keyLost
        /// Turned off or cancelled here, and the host has yet to be told.
        case offUntold
        /// Allowed, but iOS deleted this iPhone's key, as it does when the passcode is removed.
        case keyGone
    }

    enum SetUpResult: Equatable {
        case asked
        case alreadyUsed
        case failed(String)
        /// The sheet went meanwhile, and nothing is set up.
        case ended
    }

    let hostName: String
    private(set) var status: TerminalStatus?
    private(set) var screen: TerminalScreenModel?
    /// When the status was asked for; nil once the connection it came over is gone.
    private var askedAt: ContinuousClock.Instant?
    private var codeWasUsed = false
    /// Moves on as time passes, so what is drawn of a status grows old with it.
    private var tick = 0
    /// Read from the Keychain on each refresh, so drawing a row reads nothing.
    private var key: (id: KeyID, isLost: Bool)?
    /// Whether the host ever answered, so a dropped connection does not take its screens down.
    private(set) var wasReached = false

    /// How old a status may be to vouch for the request that waits: the contract's 5 s, less the
    /// half second until the row is drawn again.
    static let vouchesFor = Duration.milliseconds(4500)

    @ObservationIgnored private let hostID: KeyID
    @ObservationIgnored private let host: any TerminalHost
    @ObservationIgnored private let keyring: any TerminalKeyring
    @ObservationIgnored private let memory: TerminalMemory
    @ObservationIgnored private let deviceID: () -> KeyID?
    @ObservationIgnored private let now: () -> Date
    /// Counts time asleep, and setting the clock does not move it.
    @ObservationIgnored private let elapsed: () -> ContinuousClock.Instant
    @ObservationIgnored private let makeSurface: (@MainActor () -> any TerminalSurface)?
    /// Counts what changes the setup, so a status asked for before it is dropped.
    @ObservationIgnored private var changes = 0
    @ObservationIgnored private weak var shownAttempt: TerminalSetupAttempt?
    @ObservationIgnored private var runningAttempt: TerminalSetupAttempt?
    @ObservationIgnored private var isRemoved = false

    init(
        hostID: KeyID,
        hostName: String,
        host: any TerminalHost,
        keyring: any TerminalKeyring,
        memory: TerminalMemory,
        deviceID: @escaping () -> KeyID?,
        now: @escaping () -> Date = Date.init,
        elapsed: @escaping () -> ContinuousClock.Instant = { .now },
        makeSurface: (@MainActor () -> any TerminalSurface)? = nil
    ) {
        self.hostID = hostID
        self.hostName = hostName
        self.host = host
        self.keyring = keyring
        self.memory = memory
        self.deviceID = deviceID
        self.now = now
        self.elapsed = elapsed
        self.makeSurface = makeSurface
    }

    var setup: Setup {
        _ = tick
        if memory.owesForget(hostID) { return .offUntold }
        if codeWasUsed { return .alreadyUsed }
        guard let status else { return .unknown }
        if let pending = status.pendingKeyID {
            guard let askedAt, elapsed() - askedAt <= Self.vouchesFor else { return .unknown }
            return .waiting(hasOurKey: pending == key?.id)
        }
        if status.enabled, let enrolled = status.keyID, key?.id == enrolled {
            return key?.isLost == true ? .keyLost : .on(enrolled)
        }
        if status.enabled, key == nil, let enrolled = status.keyID, memory.keptKey(hostID) == enrolled { return .keyGone }
        return .off
    }

    /// Time passed: what was drawn may be too old by now.
    func timePassed() {
        tick += 1
    }

    /// Shells this iPhone has open on the host.
    var sessions: [TerminalSummary] { status?.sessions ?? [] }

    /// Without it Terminal can't be set up here.
    var hasFaceID: Bool { keyring.hasFaceID }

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
            // Its age counts from here: the host may answer any time after, and the reply be slow.
            let asked = elapsed()
            let status = try await host.status()
            wasReached = true
            guard before == changes else { return }
            // Screens ask side by side, and a reply to an earlier asking must not undo a later one.
            if let askedAt, asked < askedAt { return }
            key = keyring.key(for: hostID).map { ($0.id, $0.isLost) }
            if status.pendingKeyID == nil { codeWasUsed = false }
            self.status = status
            askedAt = asked
        } catch {
            // Off the host there is nothing new to say; the connection's own row says why.
        }
    }

    /// The connection dropped, so what the host answered over it is no longer fresh, nor is a
    /// reply still on its way.
    func disconnected() {
        askedAt = nil
        changes += 1
    }

    // MARK: - Setting up and turning off

    /// Refuses a code for something else, before a key is made or Face ID is asked.
    func check(scanned: String) async throws {
        try await host.check(scanned: scanned)
    }

    /// A setup sheet shows, to be ended with the host or with Terminal.
    func shows(_ attempt: TerminalSetupAttempt) {
        shownAttempt = attempt
    }

    /// Makes a Face ID key, tries it once here, and asks the host to allow it, proving the scan.
    /// Stops where it is when `attempt` ends. What was sent by then is forgotten.
    func setUp(scanned: String, attempt: TerminalSetupAttempt) async -> SetUpResult {
        // Its late answer would undo this one's key.
        guard runningAttempt == nil else { return .failed("The last setup is still finishing. Try again in a moment.") }
        runningAttempt = attempt
        defer { runningAttempt = nil }
        do {
            try await forgetIfOwed()
            try attempt.goOn()
            let key = try keyring.make()
            try await Self.tryOut(key, reason: "Set up Terminal on \(hostName)", gate: attempt.gate)
            try attempt.goOn()
            let enrollment: TerminalEnrollment
            do {
                // Owed at once, so the app may be ended while the answer is awaited.
                attempt.onEnd = { [weak self] in self?.cancelledHere() }
                defer { attempt.onEnd = nil }
                enrollment = try await host.enroll(scanned: scanned, publicKey: key.publicKey)
                try attempt.goOn()
            } catch where attempt.hasEnded {
                // Again, in case the host was told before it had the enrolment.
                cancelledHere()
                await refresh()
                return .ended
            }
            switch enrollment {
            case .waiting:
                try keyring.save(key, for: hostID)
                memory.setKeptKey(key.id, hostID)
                // Its shell is the key's before, which no one can sign for now.
                leaveScreen()
                changed()
                await refresh()
                return .asked
            case .alreadyUsed:
                // A key kept from before may be the one the code was used with, and after a
                // relaunch must not be vouched for. One in force is kept: it still opens Terminal.
                let kept = keyring.key(for: hostID)?.id
                if kept == nil || status?.enabled != true || status?.keyID != kept { forgetKey() }
                changed()
                codeWasUsed = true
                await refresh()
                return .alreadyUsed
            case .refused(let words):
                return .failed(words)
            }
        } catch {
            return attempt.hasEnded ? .ended : .failed(error.localizedDescription)
        }
    }

    /// A setup ended with its enrolment sent: its key is not kept, and the host is to forget it.
    private func cancelledHere() {
        guard !isRemoved else { return }
        forgetKey()
        memory.setOwesForget(true, hostID)
    }

    /// The key goes, and with it all that was of it, the screen's shell included.
    private func forgetKey() {
        keyring.delete(for: hostID)
        memory.setKeptKey(nil, hostID)
        key = nil
        leaveScreen()
        changed()
    }

    private func leaveScreen() {
        screen?.leave()
        screen = nil
    }

    /// Signs throwaway bytes, so a Face ID that does not work is found before anyone allows the
    /// key. It is told to no one.
    private static func tryOut(_ key: any TerminalKey, reason: String, gate: TerminalPromptGate) async throws {
        let message = Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })
        let signature = try await gate.ask { try await key.sign(message, reason: reason) }
        guard let publicKey = try? P256.Signing.PublicKey(x963Representation: key.publicKey),
              let signature = try? P256.Signing.ECDSASignature(rawRepresentation: signature),
              publicKey.isValidSignature(signature, for: message)
        else { throw TerminalKeyError.notKept }
    }

    /// Deletes the key here at once, and tells the host now or when it is next connected.
    func turnOff() async {
        endSetups()
        forgetKey()
        memory.setOwesForget(true, hostID)
        await refresh()
    }

    private func endSetups() {
        shownAttempt?.end()
        runningAttempt?.end()
    }

    private func forgetIfOwed() async throws {
        guard memory.owesForget(hostID) else { return }
        try await host.forget()
        memory.setOwesForget(false, hostID)
        changes += 1
    }

    /// What the host said before no longer tells.
    private func changed() {
        changes += 1
        status = nil
        askedAt = nil
        codeWasUsed = false
    }

    /// The host was removed from this iPhone.
    func removed() {
        isRemoved = true
        endSetups()
        forgetKey()
        memory.setOwesForget(false, hostID)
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
        // Its key signs no more, so it would only say so again.
        if screen.state == .keyLost { return leaveScreen() }
        // One still opening may yet get a shell, whose signer asks through this screen's gate.
        if !screen.holdsShell, !screen.isOpening { self.screen = nil }
    }
}

/// Holds nothing of the keys, the access or the terminal in what a log or a dump prints.
extension HostTerminal: @MainActor CustomStringConvertible, @MainActor CustomReflectable {
    var description: String { "HostTerminal" }
    var customMirror: Mirror { Mirror(self, children: []) }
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

    /// The key this iPhone last kept for a host: its id, to tell when iOS deleted it.
    func keptKey(_ host: KeyID) -> KeyID? {
        (defaults.dictionary(forKey: Self.keptKeys)?[host.hex] as? String).flatMap { KeyID(hex: $0) }
    }

    func setKeptKey(_ key: KeyID?, _ host: KeyID) {
        var kept = defaults.dictionary(forKey: Self.keptKeys) ?? [:]
        kept[host.hex] = key?.hex
        defaults.set(kept, forKey: Self.keptKeys)
    }

    private static let keptKeys = "terminalKeptKeys"
    private var owed: Set<String> { Set(defaults.stringArray(forKey: Self.key) ?? []) }
    private static let key = "terminalForgetOwed"
}
