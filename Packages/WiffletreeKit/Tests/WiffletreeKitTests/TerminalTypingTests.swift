import Foundation
import Testing
@testable import WiffletreeKit

/// Typing is taken only while attached, and nothing that waited is typed behind someone's back.
@Suite(.timeLimit(.minutes(1)))
struct TerminalTypingTests {
    private let rig = TerminalRig()
    private var host: FakeHost { rig.host }

    @Test func typingIsRefusedWhileReattachingAndTakenAgainAfter() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        // The attach is held up by a Face ID prompt that shows.
        let (released, release) = AsyncStream<Void>.makeStream()
        await host.setTerminals { $0.now += .seconds(301) }
        rig.signer.whileAsking { for await _ in released {} }
        await host.dropConnections()
        await rig.through(.askingFaceID, &events)
        await #expect(throws: TerminalError.notAttached) { try await session.send(Data("lost".utf8)) }
        release.finish()
        await rig.through(.attached, &events)
        try await session.send(Data("kept".utf8))
        try await rig.eventually { await rig.typed(session.id) == Data("kept".utf8) }
    }

    @Test func typingIsRefusedAfterTheHostRefusedSome() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.setTerminals { $0.inputFaults = [.refuse("Not now")] }
        try await session.send(Data("a".utf8))
        await rig.through(.paused(.refused("Not now")), &events)
        await #expect(throws: TerminalError.notAttached) { try await session.send(Data("b".utf8)) }
        // The numbered piece goes again as it was.
        await session.reattach()
        await rig.through(.attached, &events)
        try await rig.eventually { await rig.typed(session.id) == Data("a".utf8) }
        #expect(await host.terminals.inputs == [Data("a".utf8), Data("a".utf8)])
    }

    @Test func typingIsRefusedOnceTakenOver() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.takeOver(session.id)
        await rig.through(.ended(.closed(.takenOver)), &events)
        await #expect(throws: TerminalError.notAttached) { try await session.send(Data("x".utf8)) }
        #expect(await host.terminals.inputs.isEmpty)
    }

    @Test func typingIsRefusedUntilARelaunchedSessionAttaches() async throws {
        let (first, _, connection) = try await rig.open()
        connection.close()
        await host.dropConnections()
        let again = await rig.connect()
        defer { again.close() }
        let (released, release) = AsyncStream<Void>.makeStream()
        rig.signer.whileAsking { for await _ in released {} }
        let session = try rig.terminals.attach(to: first.id, signer: rig.signer, size: rig.size)
        var events = session.events.makeAsyncIterator()
        await rig.through(.askingFaceID, &events)
        await #expect(throws: TerminalError.notAttached) { try await session.send(Data("x".utf8)) }
        release.finish()
        await rig.through(.attached, &events)
        try await session.send(Data("y".utf8))
        try await rig.eventually { await rig.typed(first.id) == Data("y".utf8) }
    }

    /// Whoever comes back after Face ID did not type it, or no longer means it.
    @Test(arguments: [true, false])
    func aFaceIDPauseDropsWhatHasNoNumberAndResendsWhatHas(cancels: Bool) async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.setTerminals { $0.inputFaults = [.hold] }
        try await session.send(Data("numbered".utf8))
        try await rig.eventually { await host.terminals.inputSeqs == [1] }
        try await session.send(Data("rm -rf waiting".utf8))
        await host.setTerminals { $0.now += .seconds(301) }
        rig.signer.cancel(cancels)
        await host.dropConnections()
        if cancels {
            await rig.through(.paused(.faceIDNeeded), &events)
            rig.signer.cancel(false)
            await session.reattach()
        }
        await rig.through(.attached, &events)
        try await session.send(Data("!".utf8))
        try await rig.eventually { await rig.typed(session.id) == Data("numbered!".utf8) }
        #expect(await host.terminals.inputs == ["numbered", "numbered", "!"].map { Data($0.utf8) })
        #expect(await host.terminals.inputSeqs == [1, 1, 2])
    }

    /// A short drop within the token's life asks nothing, and loses nothing typed before it.
    @Test func aDropWithinTheTokensLifeKeepsWhatWaits() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.setTerminals { $0.inputFaults = [.hold] }
        try await session.send(Data("a".utf8))
        try await rig.eventually { await host.terminals.inputSeqs == [1] }
        try await session.send(Data("b".utf8))
        await host.dropConnections()
        await rig.through(.attached, &events)
        try await rig.eventually { await rig.typed(session.id) == Data("ab".utf8) }
    }
}

/// A fake host with Terminal allowed, and what opens sessions on it.
struct TerminalRig {
    typealias Events = TerminalEvents.Iterator

    let host = FakeHost()
    let signer = SoftwareSigner()
    let size = TerminalSize(cols: 80, rows: 24)
    let terminals = TerminalAccess()
    private let device = DeviceKey()

    func connect() async -> RemoteHostConnection {
        await host.pairDevice(device)
        await host.allowTerminals(key: signer.publicKey)
        let paired = PairedHost(name: host.name, publicKey: host.publicKey, addresses: [HostAddress(host: "studio.local")], level: .control)
        var options = RemoteHostConnection.Options()
        options.backoff = Backoff(first: .milliseconds(5), longest: .milliseconds(20))
        options.heartbeat = .seconds(3600)
        options.pingLimit = .milliseconds(50)
        return RemoteHostConnection(
            host: paired, deviceKey: device, store: InMemoryPairedHostStore([paired]), appVersion: "1.0",
            dialer: FakeDialer(["studio.local": .answer], host: host), options: options, terminals: terminals
        )
    }

    func open() async throws -> (session: TerminalSession, events: Events, connection: RemoteHostConnection) {
        let connection = await connect()
        let session = try await terminals.open(signer: signer, size: size)
        var events = session.events.makeAsyncIterator()
        #expect(await events.next() == .attached)
        return (session, events, connection)
    }

    @discardableResult
    func through(_ event: TerminalSession.Event, _ events: inout Events) async -> [TerminalSession.Event] {
        var seen: [TerminalSession.Event] = []
        while let next = await events.next() {
            seen.append(next)
            if next == event { break }
        }
        #expect(seen.last == event)
        return seen
    }

    func eventually(_ holds: () async -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<300 {
            if await holds() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("It never came true", sourceLocation: sourceLocation)
    }

    func typed(_ id: String) async -> Data { await host.terminals.sessions[id]?.typed ?? Data() }
}
