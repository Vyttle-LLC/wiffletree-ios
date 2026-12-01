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
        var refusesToMake = false
        var prompts: [(key: KeyID, host: KeyID, message: Data)] = []
        var made: [KeyID] = []
        var deleted: [KeyID] = []
        var before: (@Sendable () async -> Void)?
        var whileMaking: (@Sendable () async -> Void)?
        var prompting = 0
        var mostPrompting = 0
    }

    private let state = Mutex(State())

    var isAppActive: Bool { state.withLock { $0.active } }
    var promptCount: Int { state.withLock { $0.prompts.count } }
    var promptedKeys: [KeyID] { state.withLock { $0.prompts.map(\.key) } }
    var made: [KeyID] { state.withLock { $0.made } }
    var deleted: [KeyID] { state.withLock { $0.deleted } }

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
            return state.whileMaking
        }
        await trying?()
        return publicKey
    }

    /// A key kept before all the others, as if the keyring had lost their order.
    func makeOldest(for host: KeyID) async throws -> KeyID {
        let key = P256.Signing.PrivateKey()
        state.withLock { $0.keys[host, default: []].insert(key, at: 0) }
        return KeyID(publicKey: key.publicKey.x963Representation)
    }

    func sign(_ message: Data, with key: KeyID, for host: KeyID) async throws -> Data {
        let (found, cancels, before) = state.withLock { state in
            state.prompts.append((key, host, message))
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
            state.deleted.append(key)
            state.keys[host]?.removeAll { KeyID(publicKey: $0.publicKey.x963Representation) == key }
        }
    }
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

    func sign(_ message: Data, with key: KeyID, for host: KeyID) async throws -> Data {
        guard !ended.isSet else { throw CancellationError() }
        return try await keys.sign(message, with: key, for: host)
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
    func keep(_ record: SwitchRecord, of host: KeyID) { state.withLock { $0.records[host] = record } }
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
    private let state = Mutex((instant: ContinuousClock.now, milliseconds: Int64(1_795_000_000_000)))

    var instant: ContinuousClock.Instant { state.withLock { $0.instant } }
    var date: Date { state.withLock { Date(timeIntervalSince1970: Double($0.milliseconds) / 1000) } }

    func advance(_ duration: Duration) {
        state.withLock { state in
            state.instant += duration
            state.milliseconds += duration.components.seconds * 1000
        }
    }

    /// Until the hand reaches it, or this clock is let go.
    static func sleep(until deadline: ContinuousClock.Instant, on clock: @Sendable () -> HandClock?) async {
        while let instant = clock()?.instant, instant < deadline, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) }
    }
}

/// A change Kit has no command for, whatever type it is given.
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

    /// One more access to the host, in the same run of the app when `changes` are the same.
    static func access(
        _ keyring: any ControlKeyring, _ records: MemoryRecords, _ clock: HandClock, _ limit: Duration, _ changes: KeyChanges
    ) -> ControlAccess {
        ControlAccess(
            keyring: keyring, records: records, now: { clock.date }, elapsed: { clock.instant },
            sleep: { deadline in await HandClock.sleep(until: deadline, on: { [weak clock] in clock }) },
            limit: limit, changes: changes)
    }

    var hostID: KeyID { host.id }
    var prompts: Int { keyring.promptCount }

    /// Connects, and waits until the status that a new connection asks for was answered and kept.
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

    /// Drops the connection and waits for the next, whose status was answered.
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

struct TookTooLong: Error {}

func eventually(_ holds: @Sendable () async throws -> Bool) async throws {
    for _ in 0..<5000 {
        if try await holds() { return }
        try await Task.sleep(for: .milliseconds(1))
    }
    throw TookTooLong()
}
