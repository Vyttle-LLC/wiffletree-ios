import CryptoKit
import Foundation
import Synchronization
@testable import WiffletreeKit
@testable import Wiffletree

/// A terminal key in software, which only tests have.
final class SoftwareKey: TerminalKey {
    private let key = P256.Signing.PrivateKey()
    private let state = Mutex((lost: false, failure: nil as TerminalKeyError?, signatures: 0, waits: false, wrong: false))

    var publicKey: Data { key.publicKey.x963Representation }
    var isLost: Bool { state.withLock { $0.lost } }
    var signatures: Int { state.withLock { $0.signatures } }

    func lose() { state.withLock { $0.lost = true } }
    func fail(_ failure: TerminalKeyError?) { state.withLock { $0.failure = failure } }
    /// Face ID's sheet stays up until it is cancelled.
    func wait(_ waits: Bool) { state.withLock { $0.waits = waits } }
    func signWrongly() { state.withLock { $0.wrong = true } }

    /// The match comes once the stream ends, even for a prompt that was taken down meanwhile.
    func hold(_ gate: AsyncStream<Void>?) { self.gate.withLock { $0 = gate } }
    private let gate = Mutex(nil as AsyncStream<Void>?)

    func sign(_ message: Data, reason: String) async throws(TerminalKeyError) -> Data {
        let now = state.withLock { state in
            state.signatures += 1
            return state
        }
        if now.lost { throw .lost }
        if let gate = gate.withLock({ $0 }) { await Task.detached { for await _ in gate {} }.value }
        if now.waits {
            try? await Task.sleep(for: .seconds(30))
            throw .cancelled
        }
        if let failure = now.failure { throw failure }
        do {
            return try key.signature(for: now.wrong ? Data("other".utf8) : message).rawRepresentation
        } catch {
            throw .notMatched
        }
    }
}

final class FakeKeyring: TerminalKeyring {
    private let state = Mutex((keys: [KeyID: SoftwareKey](), next: SoftwareKey(), made: 0, unavailable: false))

    /// The key the next `make` gives.
    var next: SoftwareKey { state.withLock { $0.next } }
    var made: Int { state.withLock { $0.made } }
    func kept(for host: KeyID) -> SoftwareKey? { state.withLock { $0.keys[host] } }
    private let face = Mutex(true)
    var hasFaceID: Bool { face.withLock { $0 } }
    func setHasFaceID(_ has: Bool) { face.withLock { $0 = has } }
    /// The next `make` gives another key.
    func renew() { state.withLock { $0.next = SoftwareKey() } }
    func setUnavailable() { state.withLock { $0.unavailable = true } }

    func make() throws(TerminalKeyError) -> any TerminalKey {
        let key: SoftwareKey? = state.withLock { state in
            state.made += 1
            return state.unavailable ? nil : state.next
        }
        guard let key else { throw .faceIDUnavailable }
        return key
    }

    func key(for host: KeyID) -> (any TerminalKey)? { kept(for: host) }
    func save(_ key: any TerminalKey, for host: KeyID) throws(TerminalKeyError) {
        let key = key as! SoftwareKey
        state.withLock { $0.keys[host] = key }
    }
    func delete(for host: KeyID) { state.withLock { $0.keys[host] = nil } }
}

/// A host's terminals the test drives.
final class FakeTerminalHost: TerminalHost {
    struct State {
        var enabled = false
        var pendingKeyID: KeyID?
        var keyID: KeyID?
        var networkAllowed = true
        var sessions: [(id: String, openedAt: Int64)] = []
        var enrollment = TerminalEnrollment.waiting
        var checkError: TerminalError?
        var offline = false
        var calls: [String] = []
        var enrolled: Data?
        var devices: [TerminalDevice] = []
        var shell = FakeShell(id: "t1")
        /// Held by `status` until released, when given.
        var statusGate: AsyncStream<Void>?
        /// Each holds its command until the stream ends; an enrolment has come by then.
        var checkGate: AsyncStream<Void>?
        var enrollGate: AsyncStream<Void>?
        var forgetGate: AsyncStream<Void>?
        /// The link is lost before the enrolment's answer.
        var enrollFails = false
        /// Held by `openShell`, after the signature, until released.
        var openGate: AsyncStream<Void>?
    }

    private let state = Mutex(State())
    var calls: [String] { state.withLock { $0.calls } }
    var shell: FakeShell { state.withLock { $0.shell } }
    var enrolled: Data? { state.withLock { $0.enrolled } }
    func set(_ change: (inout State) -> Void) { state.withLock { change(&$0) } }

    private func call(_ name: String) throws -> State {
        let state = state.withLock { state in
            state.calls.append(name)
            return state
        }
        if state.offline { throw ConnectionError.notConnected }
        return state
    }

    func status() async throws -> TerminalStatus {
        let state = try call("status")
        if let gate = state.statusGate { for await _ in gate { break } }
        return TerminalStatus.fake(
            enabled: state.enabled, pendingKeyID: state.pendingKeyID, keyID: state.keyID, networkAllowed: state.networkAllowed,
            sessions: state.sessions.map { TerminalSummary.fake($0.id, openedAt: $0.openedAt) })
    }

    func check(scanned: String) async throws {
        let state = try call("check")
        if let gate = state.checkGate { for await _ in gate {} }
        if let error = state.checkError { throw error }
    }

    func enroll(scanned: String, publicKey: Data) async throws -> TerminalEnrollment {
        let state = try call("enroll")
        self.state.withLock {
            $0.enrolled = publicKey
            if state.enrollment == .waiting { $0.pendingKeyID = KeyID(publicKey: publicKey) }
        }
        if let gate = state.enrollGate { for await _ in gate {} }
        if state.enrollFails { throw ConnectionError.closed }
        return state.enrollment
    }

    func forget() async throws {
        let state = try call("forget")
        if let gate = state.forgetGate { for await _ in gate {} }
        self.state.withLock { ($0.enabled, $0.pendingKeyID, $0.keyID) = (false, nil, nil) }
    }
    func devices() async throws -> [TerminalDevice] { try call("devices").devices }
    func turnOff(device: KeyID) async throws { _ = try call("turnOff \(device.short)") }
    func stop(_ terminalID: String, of device: KeyID) async throws { _ = try call("stop \(terminalID) of \(device.short)") }

    func openShell(signer: any TerminalSigner, size: TerminalSize) async throws -> any TerminalShell {
        let state = try call("open")
        state.shell.setSigner(signer)
        _ = try await signer.sign(Data("open".utf8))
        if let gate = state.openGate { for await _ in gate { break } }
        return state.shell
    }

    func attachShell(to id: String, signer: any TerminalSigner, size: TerminalSize) throws -> any TerminalShell {
        let state = try call("attach \(id)")
        state.shell.setSigner(signer)
        return state.shell
    }
}

final class FakeShell: TerminalShell {
    let id: String
    private let events = TerminalEvents()
    private let state = Mutex((drawn: [UInt64](), reattached: 0, closed: 0, signer: nil as (any TerminalSigner)?, offset: UInt64(0)))

    init(id: String) { self.id = id }

    var shellEvents: any AsyncSequence<TerminalSession.Event, Never> & Sendable { events }
    var drawn: [UInt64] { state.withLock { $0.drawn } }
    var reattached: Int { state.withLock { $0.reattached } }
    var closed: Int { state.withLock { $0.closed } }
    /// Keeps its first, as a session does.
    func setSigner(_ signer: any TerminalSigner) { state.withLock { if $0.signer == nil { $0.signer = signer } } }

    func yield(_ event: TerminalSession.Event) { events.yield(event) }

    /// Its last event, as a session ends.
    func end(_ ending: TerminalSession.Ending) {
        events.yield(.ended(ending))
        events.finish()
    }

    private let input = Mutex((typed: Data(), refusal: nil as TerminalError?))
    var typed: Data { input.withLock { $0.typed } }
    func refuse(_ error: TerminalError?) { input.withLock { $0.refusal = error } }

    func print(_ text: String, isReplay: Bool = false) {
        let data = Data(text.utf8)
        let offset = state.withLock { state in
            defer { state.offset += UInt64(data.count) }
            return state.offset
        }
        yield(.output(TerminalOutput(offset: offset, bytes: TerminalBytes(data), isReplay: isReplay)))
    }

    /// Asks the signer, as a session does when its token has expired.
    func askToAttach() async {
        let signer = state.withLock { $0.signer }
        yield(.askingFaceID)
        do {
            _ = try await signer?.sign(Data("attach".utf8))
            entry.withLock { $0.isLetIn = true }
            yield(.attached)
        } catch {
            yield(.paused(.faceIDNeeded))
        }
    }

    func send(_ bytes: Data) async throws {
        try input.withLock { input in
            if let refusal = input.refusal { throw refusal }
            input.typed += bytes
        }
    }
    private let told = Mutex((sizes: [TerminalSize](), answers: [(bytes: Data, offset: UInt64)](), startedOver: 0))
    var sizes: [TerminalSize] { told.withLock { $0.sizes } }
    var answers: [(bytes: Data, offset: UInt64)] { told.withLock { $0.answers } }
    var startedOver: Int { told.withLock { $0.startedOver } }

    func resize(to size: TerminalSize) async { told.withLock { $0.sizes.append(size) } }
    func answer(_ bytes: Data, to output: TerminalOutput) async { told.withLock { $0.answers.append((bytes, output.offset)) } }
    enum Anew {
        /// The token still lets in.
        case token
        /// The token expired, so the signer is asked.
        case faceID
        /// Nothing comes back, as over a dead link.
        case nothing
    }
    private let entry = Mutex((isLetIn: true, anew: Anew.token, asked: 0, letGo: 0))
    /// How often someone came back, and how the shell then lets them in.
    var returns: Int { entry.withLock { $0.asked } }
    var lettingGo: Int { entry.withLock { $0.letGo } }
    func setAnew(_ anew: Anew) { entry.withLock { $0.anew = anew } }
    var isLetIn: Bool { get async { entry.withLock { $0.isLetIn } } }

    func attachAnew() async {
        let anew = entry.withLock { state in
            state.asked += 1
            state.isLetIn = false
            return state.anew
        }
        if anew == .nothing { return }
        yield(.reattaching)
        if anew == .faceID {
            Task { await askToAttach() }
        } else {
            entry.withLock { $0.isLetIn = true }
            yield(.attached)
        }
    }

    func letGo() async { entry.withLock { $0.letGo += 1 } }

    func startOver() async { told.withLock { $0.startedOver += 1 } }
    func drew(upTo offset: UInt64) async { state.withLock { $0.drawn.append(offset) } }
    func reattach() async { state.withLock { $0.reattached += 1 } }
    func close() async throws { state.withLock { $0.closed += 1 } }
}

/// Keeps what it was fed, the first piece slowly when asked.
@MainActor
final class FakeSurface: TerminalSurface {
    private(set) var text = ""
    private(set) var losses = 0
    private var delay: Duration
    var onOutcome: ((TerminalOutcome, _ era: Int) async -> Void)?
    var onAnswer: ((Data) async -> Void)?
    private(set) var asked: [(request: TerminalRequest, era: Int)] = []
    private(set) var forgets = 0
    private(set) var isAbandoned = false
    var takesRequests = true
    /// What it answers to any output.
    var answers = Data()

    init(firstTakes delay: Duration = .zero) { self.delay = delay }

    private(set) var replayed = ""

    func ask(_ request: TerminalRequest, era: Int) -> Bool {
        if takesRequests { asked.append((request, era)) }
        return takesRequests
    }
    func forgetRequests() { forgets += 1 }
    func abandon() { isAbandoned = true }

    func feed(_ output: TerminalOutput) async -> Data {
        let data = output.data
        if output.isReplay { replayed += String(decoding: data, as: UTF8.self) }
        let delay = delay
        self.delay = .zero
        if delay > .zero { try? await Task.detached { try await Task.sleep(for: delay) }.value }
        text += String(decoding: data, as: UTF8.self)
        return answers
    }

    func outputWasLost() async { losses += 1 }
}

extension HostTerminal {
    /// As a setup sheet that stays on screen does.
    func setUp(scanned: String) async -> SetUpResult {
        let attempt = TerminalSetupAttempt()
        attempt.gate.open()
        return await setUp(scanned: scanned, attempt: attempt)
    }
}

extension TerminalStatus {
    static func fake(
        enabled: Bool = false, pendingKeyID: KeyID? = nil, keyID: KeyID? = nil, networkAllowed: Bool = true, sessions: [TerminalSummary] = []
    ) -> TerminalStatus {
        TerminalStatus(enabled: enabled, pendingKeyID: pendingKeyID, keyID: keyID, networkAllowed: networkAllowed, sessions: sessions)
    }
}

extension TerminalSummary {
    static func fake(_ id: String, openedAt: Int64 = 0, attached: Bool = false, endsAt: Int64? = nil) -> TerminalSummary {
        TerminalSummary(terminalID: id, openedAt: openedAt, attached: attached, endsAt: endsAt)
    }
}

extension TerminalDevice {
    static func fake(_ name: String, id: KeyID = DeviceKey().id, enabled: Bool = true, sessions: [TerminalSummary] = []) -> TerminalDevice {
        TerminalDevice(deviceID: id, name: name, enabled: enabled, sessions: sessions)
    }
}
