import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import WiffletreeKit

/// Control keys in software, counting how often they prompted.
final class SoftwareKeyring: ControlKeyring {
    struct Cancelled: Error {}

    private struct State {
        var keys: [KeyID: [P256.Signing.PrivateKey]] = [:]
        var active = true
        var cancels = false
        var promptedKeys: [KeyID] = []
        var reasons: [String] = []
        var made: [KeyID] = []
        var before: (@Sendable () async -> Void)?
        var whileMaking: (@Sendable () async -> Void)?
        var prompting = 0
        var mostPrompting = 0
    }

    private let state = Mutex(State())

    var isAppActive: Bool { state.withLock { $0.active } }
    var promptCount: Int { promptedKeys.count }
    var promptedKeys: [KeyID] { state.withLock { $0.promptedKeys } }
    var made: [KeyID] { state.withLock { $0.made } }
    /// What each prompt said it was for.
    var reasons: [String] { state.withLock { $0.reasons } }

    func setActive(_ active: Bool) { state.withLock { $0.active = active } }
    func cancel(_ cancels: Bool) { state.withLock { $0.cancels = cancels } }

    /// What happens while the person is asked.
    func whileAsking(_ work: (@Sendable () async -> Void)?) { state.withLock { $0.before = work } }

    /// What happens while a new key, already kept, is tried against the face.
    func whileMaking(_ work: (@Sendable () async -> Void)?) { state.withLock { $0.whileMaking = work } }

    /// The most prompts there ever were at once.
    var mostPrompting: Int { state.withLock { $0.mostPrompting } }

    func keys(for host: KeyID) -> [KeyID] {
        state.withLock { $0.keys[host, default: []].map { KeyID(publicKey: $0.publicKey.x963Representation) } }
    }

    func make(for host: KeyID) async throws -> Data {
        let key = P256.Signing.PrivateKey()
        let publicKey = key.publicKey.x963Representation
        let trying = state.withLock { state in
            state.keys[host, default: []].append(key)
            state.made.append(KeyID(publicKey: publicKey))
            state.prompting += 1
            state.mostPrompting = max(state.mostPrompting, state.prompting)
            return state.whileMaking
        }
        await trying?()
        state.withLock { $0.prompting -= 1 }
        return publicKey
    }

    /// A key kept before all the others, as if the keyring had lost their order.
    func makeOldest(for host: KeyID) async throws -> KeyID {
        let key = P256.Signing.PrivateKey()
        state.withLock { $0.keys[host, default: []].insert(key, at: 0) }
        return KeyID(publicKey: key.publicKey.x963Representation)
    }

    func sign(_ message: Data, with key: KeyID, for host: KeyID, reason: String) async throws -> Data {
        let (found, cancels, before) = state.withLock { state in
            state.promptedKeys.append(key)
            state.reasons.append(reason)
            state.prompting += 1
            state.mostPrompting = max(state.mostPrompting, state.prompting)
            let found = state.keys[host, default: []].first { KeyID(publicKey: $0.publicKey.x963Representation) == key }
            return (found, state.cancels, state.before)
        }
        await before?()
        state.withLock { $0.prompting -= 1 }
        guard let found, !cancels else { throw Cancelled() }
        return try found.signature(for: message).rawRepresentation
    }

    func delete(_ key: KeyID, for host: KeyID) {
        state.withLock { state in
            state.keys[host]?.removeAll { KeyID(publicKey: $0.publicKey.x963Representation) == key }
        }
    }
}

/// A keyring with no keys, which can be made not to answer.
final class BlockedKeyring: ControlKeyring {
    private let state = Mutex((isBlocked: false, waiting: 0))
    private let gate = DispatchSemaphore(value: 0)

    var isAppActive: Bool { true }
    /// How many reads of the keys wait, such as a recovery's and a status's.
    var waiting: Int { state.withLock { $0.waiting } }

    func block() { state.withLock { $0.isBlocked = true } }

    /// Lets every waiting read go: one left waiting would hold its task for good.
    func letGo() {
        let waiting = state.withLock { state in
            state.isBlocked = false
            defer { state.waiting = 0 }
            return state.waiting
        }
        for _ in 0..<waiting { gate.signal() }
    }

    func keys(for host: KeyID) -> [KeyID] {
        let isBlocked = state.withLock { state in
            if state.isBlocked { state.waiting += 1 }
            return state.isBlocked
        }
        if isBlocked { gate.wait() }
        return []
    }

    func make(for host: KeyID) async throws -> Data { throw CancellationError() }
    func sign(_ message: Data, with key: KeyID, for host: KeyID, reason: String) async throws -> Data { throw CancellationError() }
    func delete(_ key: KeyID, for host: KeyID) {}
}

/// The keys as one run of the app sees them. They outlive it, and once it has ended it does nothing more.
final class RunKeyring: ControlKeyring {
    private let keys: SoftwareKeyring
    private let ended = Latch()

    init(_ keys: SoftwareKeyring) {
        self.keys = keys
    }

    func end() { ended.set() }

    var isAppActive: Bool { !ended.isSet }

    func keys(for host: KeyID) throws -> [KeyID] {
        guard !ended.isSet else { throw CancellationError() }
        return keys.keys(for: host)
    }

    func make(for host: KeyID) async throws -> Data {
        guard !ended.isSet else { throw CancellationError() }
        let key = try await keys.make(for: host)
        guard !ended.isSet else { throw CancellationError() }
        return key
    }

    func sign(_ message: Data, with key: KeyID, for host: KeyID, reason: String) async throws -> Data {
        guard !ended.isSet else { throw CancellationError() }
        return try await keys.sign(message, with: key, for: host, reason: reason)
    }

    func delete(_ key: KeyID, for host: KeyID) {
        if !ended.isSet { keys.delete(key, for: host) }
    }
}

/// Records in memory, with every write that came.
final class MemoryRecords: SwitchRecordStore {
    struct Unreadable: Error {}

    private struct State {
        var records: [KeyID: SwitchRecord] = [:]
        var warnings: [KeyID: [SwitchWarning]] = [:]
        var writes = 0
        var isUnreadable = false
    }

    private let state = Mutex(State())

    var writes: Int { state.withLock { $0.writes } }
    func warnings(of host: KeyID) -> [SwitchWarning] { state.withLock { $0.warnings[host, default: []] } }
    func kept(of host: KeyID) -> SwitchRecord? { state.withLock { $0.records[host] } }
    func setUnreadable(_ unreadable: Bool) { state.withLock { $0.isUnreadable = unreadable } }
    /// The person dismisses what is shown.
    func dismiss(of host: KeyID) { state.withLock { $0.warnings[host] = nil } }

    func record(of host: KeyID) throws -> SwitchRecord? {
        try state.withLock { state in
            guard !state.isUnreadable else { throw Unreadable() }
            return state.records[host]
        }
    }

    func save(_ record: SwitchRecord, raising warnings: [SwitchWarning], of host: KeyID) {
        state.withLock { state in
            state.writes += 1
            state.records[host] = record
            state.warnings[host, default: []] += warnings
        }
    }
}

/// The phone's two clocks, moved by hand.
final class HandClock: Sendable {
    private struct State {
        var instant = ContinuousClock.now
        var milliseconds = Int64(1_795_000_000_000)
        var sleepers: [(deadline: ContinuousClock.Instant, continuation: CheckedContinuation<Void, Never>)] = []
    }

    private let state = Mutex(State())

    deinit {
        for sleeper in state.withLock({ $0.sleepers }) { sleeper.continuation.resume() }
    }

    var instant: ContinuousClock.Instant { state.withLock { $0.instant } }
    var date: Date { state.withLock { Date(timeIntervalSince1970: Double($0.milliseconds) / 1000) } }

    func advance(_ duration: Duration) {
        let due = state.withLock { state in
            state.instant += duration
            state.milliseconds += duration.components.seconds * 1000
            let instant = state.instant
            let due = state.sleepers.filter { $0.deadline <= instant }
            state.sleepers.removeAll { $0.deadline <= instant }
            return due.map(\.continuation)
        }
        for continuation in due { continuation.resume() }
    }

    /// Waits until the hand reaches it, or this clock is let go, which a sleeper does not keep.
    static func sleep(until deadline: ContinuousClock.Instant, on clock: @Sendable () -> HandClock?) async {
        await withCheckedContinuation { continuation in
            guard let clock = clock() else { return continuation.resume() }
            let isDue = clock.state.withLock { state in
                if state.instant >= deadline { return true }
                state.sleepers.append((deadline, continuation))
                return false
            }
            if isDue { continuation.resume() }
        }
    }
}

// Changes Kit has no command for.

struct AssistantCommand: ChangeCommand {
    typealias Reply = NoReply
    static let type = "send_to_assistant"
    var id = "a1"
    var body = "Hi"
}

struct TicketCommand: ChangeCommand {
    typealias Reply = NoReply
    static let type = "create_ticket"
    var title = "T"
}

struct AnyChange: ChangeCommand {
    typealias Reply = NoReply
    static let type = "a_change"
}

/// A phone with Face ID for Control and one host, over the in-process fake.
final class ControlBench: Sendable {
    let host = FakeHost()
    let device = DeviceKey()
    let keyring = SoftwareKeyring()
    let records: MemoryRecords
    let clock = HandClock()
    let access: ControlAccess

    init(records: MemoryRecords = MemoryRecords(), limit: Duration = .seconds(30)) {
        self.records = records
        access = Self.access(keyring, records, clock, limit, KeyChanges())
    }

    /// One more access to the host, in the same run of the app when `changes` and `prompts` are the same.
    static func access(
        _ keyring: any ControlKeyring, _ records: MemoryRecords, _ clock: HandClock, _ limit: Duration, _ changes: KeyChanges,
        _ prompts: PromptTurn = PromptTurn()
    ) -> ControlAccess {
        ControlAccess(
            keyring: keyring, records: records, now: { clock.date }, elapsed: { clock.instant },
            sleep: { deadline in await HandClock.sleep(until: deadline, on: { [weak clock] in clock }) },
            limit: limit, changes: changes, prompts: prompts)
    }

    var hostID: KeyID { host.id }
    var prompts: Int { keyring.promptCount }

    /// Connects. Nothing is waited for.
    func connect(capabilities: [String] = ["events", "uploads", "control-check"], level: AccessLevel = .control) async -> RemoteHostConnection {
        await host.pairDevice(device)
        await host.setCapabilities(capabilities)
        await host.setControl { $0.level = level.rawValue }
        return open(level: level)
    }

    func open(level: AccessLevel = .control, access: ControlAccess? = nil) -> RemoteHostConnection {
        let paired = PairedHost(name: host.name, publicKey: host.publicKey, addresses: [HostAddress(host: "studio.local")], level: level)
        var options = RemoteHostConnection.Options()
        options.backoff = Backoff(first: .milliseconds(1), longest: .milliseconds(5))
        options.heartbeat = .seconds(3600)
        return RemoteHostConnection(
            host: paired, deviceKey: device, store: InMemoryPairedHostStore([paired]), appVersion: "1.0",
            dialer: FakeDialer(["studio.local": .answer], host: host), options: options, control: access ?? self.access
        )
    }

    /// Connected with the switch on and this phone's key in force, not checked.
    func required() async throws -> RemoteHostConnection {
        let key = try await keyring.make(for: hostID)
        await host.setControl { control in
            control.required = true
            control.key = key
        }
        let connection = await connect()
        try await eventually { self.records.kept(of: self.hostID) != nil }
        return connection
    }

    /// The same after a prompt.
    func checked() async throws -> RemoteHostConnection {
        let connection = try await required()
        _ = try await connection.request(AnyChange(), from: ControlTap())
        return connection
    }

    func received(_ type: String) async -> [String] {
        await host.control.received.filter { $0.contains("\"type\":\"\(type)\"") }
    }

    func count(_ type: String) async -> Int { await received(type).count }

    /// Drops the connection and waits for the next, whose status the host was asked for.
    func reconnect(_ connection: RemoteHostConnection) async throws {
        let hellos = await host.control.hellos.count
        let statuses = await count("control_status")
        await host.dropConnections()
        try await eventually { await self.host.control.hellos.count > hellos }
        _ = try await afterReconnect(connection)
        if await host.capabilities.contains("control-check"), await host.control.level == "control" {
            try await eventually { await self.count("control_status") > statuses }
        }
    }

    /// A read, over as many tries as it takes.
    func afterReconnect(_ connection: RemoteHostConnection) async throws {
        try await eventually { (try? await connection.request(SnapshotCommand())) != nil }
    }
}

/// A value that closures share. A local `Mutex` can't be captured by one that escapes: it is not
/// copied, and the capture is of the variable itself.
final class Locked<Value: Sendable>: Sendable {
    private let mutex: Mutex<Value>

    init(_ value: Value) {
        mutex = Mutex(value)
    }

    var value: Value { mutex.withLock { $0 } }

    func change(_ change: @Sendable (inout Value) -> Void) {
        mutex.withLock { change(&$0) }
    }
}

/// Waits until the gate opens, also in a task that was cancelled, which `for await` would end at once.
func outlast(_ gate: AsyncStream<Void>) async {
    await Task { for await _ in gate {} }.value
}

struct TookTooLong: Error {}

func eventually(sourceLocation: SourceLocation = #_sourceLocation, _ holds: @Sendable () async throws -> Bool) async throws {
    for _ in 0..<5000 {
        if try await holds() { return }
        try await Task.sleep(for: .milliseconds(1))
    }
    Issue.record("It never came true", sourceLocation: sourceLocation)
    throw TookTooLong()
}
