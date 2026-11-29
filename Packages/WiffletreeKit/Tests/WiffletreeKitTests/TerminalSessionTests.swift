import Foundation
import Testing
@testable import WiffletreeKit

@Suite(.timeLimit(.minutes(1)))
struct TerminalSessionTests {
    private typealias Events = TerminalEvents.Iterator

    private let host = FakeHost()
    private let device = DeviceKey()
    private let signer = SoftwareSigner()
    private let size = TerminalSize(cols: 80, rows: 24)
    private let terminals = TerminalAccess()

    /// A connection to the host, with terminals allowed unless `allowed` is false.
    private func connect(allowed: Bool = true) async -> RemoteHostConnection {
        await host.pairDevice(device)
        if allowed { await host.allowTerminals(key: signer.publicKey) }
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

    private func open() async throws -> (session: TerminalSession, events: Events, connection: RemoteHostConnection) {
        let connection = await connect()
        let session = try await terminals.open(signer: signer, size: size)
        var events = session.events.makeAsyncIterator()
        #expect(await events.next() == .attached)
        return (session, events, connection)
    }

    private func bytes(_ text: String) -> Data { Data(text.utf8) }

    /// The text of outputs from here on, until `count` bytes came.
    private func output(_ count: Int, from events: inout Events) async -> Data {
        var shown = Data()
        while shown.count < count, let event = await events.next() {
            if case .output(let output) = event { shown += output.bytes.data }
        }
        return shown
    }

    /// The events up to and including `event`.
    private func through(_ event: TerminalSession.Event, _ events: inout Events) async -> [TerminalSession.Event] {
        var seen: [TerminalSession.Event] = []
        while let next = await events.next() {
            seen.append(next)
            if next == event { break }
        }
        #expect(seen.last == event)
        return seen
    }

    private func rest(of events: inout Events) async -> [TerminalSession.Event] {
        var seen: [TerminalSession.Event] = []
        while let next = await events.next() { seen.append(next) }
        return seen
    }

    private func eventually(_ holds: () async -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<500 {
            if await holds() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("It never came true", sourceLocation: sourceLocation)
    }

    private func typed(_ id: String) async -> Data { await host.terminals.sessions[id]?.typed ?? Data() }

    // MARK: - Capability and setting up

    @Test func noTerminalCommandIsSentWithoutTheCapability() async throws {
        let connection = await connect(allowed: false)
        defer { connection.close() }
        let error = ConnectionError.terminalNotOffered
        await #expect(throws: error) { try await terminals.status() }
        await #expect(throws: error) { 
            try await terminals.enroll(scanned: await host.openSetup(secret: Data(count: 16), for: device.id), publicKey: signer.publicKey)
        }
        await #expect(throws: error) { try await terminals.forget() }
        await #expect(throws: error) { try await terminals.open(signer: signer, size: size) }
        let session = try terminals.attach(to: "t",signer: signer, size: size)
        var events = session.events.makeAsyncIterator()
        #expect(await rest(of: &events) == [.reattaching, .ended(.connectionStopped(error))])
        #expect(await host.commands.allSatisfy { !$0.hasPrefix("terminal_") })
        #expect(signer.messages.isEmpty)
    }

    @Test func aReconnectThatLosesTheCapabilitySendsNothing() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        // A numbered piece is waiting to be sent again.
        await host.setTerminals { $0.inputFaults = [.hold] }
        try await session.send(bytes("ls\n"))
        try await eventually { await host.terminals.inputSeqs == [1] }
        await host.offer(["events"])
        let before = await host.commands.count { $0.hasPrefix("terminal_") }
        await host.dropConnections()
        _ = await through(.ended(.connectionStopped(.terminalNotOffered)), &events)
        #expect(await host.commands.count { $0.hasPrefix("terminal_") } == before)
    }

    /// Code that holds the connection, such as for files, with a terminal open on it.
    @Test func theGeneralCommandAPICannotSendTerminalCommands() async throws {
        let (session, _, connection) = try await open()
        defer { connection.close() }
        let sent = await host.commands.count { $0.hasPrefix("terminal_") }
        let files: any HostConnection = connection
        let error = ConnectionError.terminalNotOffered
        await #expect(throws: error) { try await files.request(TerminalStatusCommand()) }
        await #expect(throws: error) { try await files.request(TerminalNonceCommand()) }
        await #expect(throws: error) { try await files.request(TerminalCloseCommand(terminalID: session.id)) }
        await #expect(throws: error) {
            try await files.request(TerminalInputCommand(terminalID: session.id, seq: 1, bytes: TerminalBytes(bytes("x"))))
        }
        await #expect(throws: error) { try await files.request(HandWrittenInput(terminalID: session.id)) }
        // A command cannot pass a terminal's type off as one of its fields either.
        _ = try await files.request(DisguisedInput(terminalID: session.id))
        #expect(await host.commands.last == "ping")
        #expect(await host.commands.count { $0.hasPrefix("terminal_") } == sent)
        #expect(await typed(session.id).isEmpty)
    }

    private struct HandWrittenInput: HostCommand {
        typealias Reply = NoReply
        static let type = "terminal_input"
        let terminalID: String
        let seq = 1
        let bytes = "eA=="
        private enum CodingKeys: String, CodingKey { case terminalID = "terminalId", seq, bytes }
    }

    private struct DisguisedInput: HostCommand {
        typealias Reply = NoReply
        static let type = "ping"
        let type = "terminal_input"
        let terminalID: String
        let seq = 1
        let bytes = "eA=="
        private enum CodingKeys: String, CodingKey { case type, terminalID = "terminalId", seq, bytes }
    }

    @Test func enrolsIsAllowedAndForgets() async throws {
        let connection = await connect(allowed: false)
        defer { connection.close() }
        await host.offer(["events", "terminal"])
        let key = KeyID(publicKey: signer.publicKey)
        var status = try await terminals.status()
        #expect(!status.enabled && status.pendingKeyID == nil && status.keyID == nil && status.networkAllowed && status.sessions.isEmpty)

        let code = await host.openSetup(secret: Data((0..<16).map { UInt8($0) }), for: device.id)
        #expect(try await terminals.enroll(scanned: code, publicKey: signer.publicKey) == .waiting)
        status = try await terminals.status()
        #expect(!status.enabled && status.pendingKeyID == key)

        await host.allowPendingKey()
        let session = try await terminals.open(signer: signer, size: size)
        status = try await terminals.status()
        #expect(status.enabled && status.pendingKeyID == nil && status.keyID == key)
        #expect(status.sessions.map(\.terminalID) == [session.id])
        #expect(status.sessions.first?.attached == true)
        #expect(status.sessions.first?.endsAt == nil)

        try await terminals.forget()
        var events = session.events.makeAsyncIterator()
        #expect(await rest(of: &events) == [.attached, .ended(.closed(.revoked))])
        status = try await terminals.status()
        #expect(!status.enabled && status.keyID == nil)
    }

    @Test func theDemoRefuses() async throws {
        let demo = DemoHostConnection()
        defer { demo.close() }
        await #expect(throws: DemoHostConnection.notAvailable) { try await TerminalAccess.demo().open(signer: signer, size: size) }
        await #expect(throws: DemoHostConnection.notAvailable) { try await TerminalAccess.demo().status() }
        await #expect(throws: DemoHostConnection.notAvailable) { try await demo.request(TerminalStatusCommand()) }
        #expect(!DemoHostConnection.capabilities.contains("terminal"))
    }

    // MARK: - Opening

    @Test func opensWithOneSignatureAndCarriesBothWays() async throws {
        await host.setTerminals { $0.printsBeforeOpenReply = Data("early ".utf8) }
        var (session, events, connection) = try await open()
        defer { connection.close() }
        #expect(signer.messages.count == 1)
        #expect(await host.terminals.sessions[session.id]?.size == [80, 24])
        try await session.send(bytes("echo hi\n"))
        try await eventually { await typed(session.id) == bytes("echo hi\n") }
        await host.printed(bytes("hi\n"), in: session.id)
        #expect(await output(9, from: &events) == bytes("early hi\n"))
        await session.resize(to: TerminalSize(cols: 100, rows: 40))
        try await eventually { await host.terminals.sessions[session.id]?.size == [100, 40] }
    }

    @Test func aRefusedOrCancelledOpenThrowsAndOpensNothing() async throws {
        let connection = await connect()
        defer { connection.close() }
        signer.cancel(true)
        await #expect(throws: SoftwareSigner.Cancelled.self) { try await terminals.open(signer: signer, size: size) }
        signer.cancel(false)
        await host.setTerminals { $0.enabled = false }
        await #expect(throws: ConnectionError.commandFailed("Terminal is off for this device. Allow it on Studio Mac")) {
            try await terminals.open(signer: signer, size: size)
        }
        await #expect(throws: TerminalError.faceIDNeeded) {
            await host.setTerminals { $0.enabled = true }
            return try await terminals.open(signer: SoftwareSigner(), size: size)
        }
        #expect(await host.terminals.sessions.isEmpty)
    }

    // MARK: - Input across drops

    @Test(arguments: [true, false])
    func aDropInTheMiddleOfInputTypesNothingTwiceAndLosesNothing(applied: Bool) async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        let paste = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 / 7) })
        await host.setTerminals { $0.inputFaults = [applied ? .dropAfterApplying : .dropBeforeApplying] }
        try await session.send(paste)
        _ = await through(.attached, &events)
        try await session.send(bytes("typed after"))
        try await eventually { await typed(session.id).count >= paste.count + 11 }
        #expect(await typed(session.id) == paste + bytes("typed after"))
        #expect(await host.terminals.inputSeqs == (applied ? [1, 2, 3, 4] : [1, 1, 2, 3, 4]))
        #expect(signer.messages.count == 1)
    }

    @Test func onlyOnePieceIsWithTheHostAtATime() async throws {
        let (session, _, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.inputFaults = [.hold] }
        try await session.send(bytes("a"))
        try await eventually { await host.terminals.inputSeqs == [1] }
        try await session.send(bytes("b"))
        try await session.send(bytes("c"))
        await host.dropConnections()
        try await eventually { await typed(session.id) == bytes("abc") }
        #expect(await host.terminals.inputSeqs == [1, 1, 2])
    }

    @Test func fullInputGoesAgainUnchangedUntilThereIsRoom() async throws {
        let (session, _, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.inputFaults = [.full, .full, .full] }
        let start = ContinuousClock.now
        try await session.send(bytes("first"))
        try await eventually { await host.terminals.inputSeqs.count >= 1 }
        // What is typed meanwhile joins the next number, never the one already sent.
        try await session.send(bytes(" and"))
        try await session.send(bytes(" more"))
        try await eventually { await typed(session.id) == bytes("first and more") }
        // 100, 200 and 400 ms between the tries.
        #expect(ContinuousClock.now - start >= .milliseconds(700))
        #expect(await host.terminals.inputSeqs == [1, 1, 1, 1, 2])
        #expect(await host.terminals.inputs == Array(repeating: bytes("first"), count: 4) + [bytes(" and more")])
    }

    @Test(arguments: [true, false])
    func aDropWhileFullTypesOnce(applied: Bool) async throws {
        let (session, _, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.inputFaults = [.full, applied ? .dropAfterApplying : .dropBeforeApplying, .full] }
        try await session.send(bytes("a"))
        try await eventually { await !host.terminals.inputSeqs.isEmpty }
        try await session.send(bytes("b"))
        try await eventually { await typed(session.id) == bytes("ab") }
        #expect(await host.terminals.inputSeqs == (applied ? [1, 1, 2, 2] : [1, 1, 1, 1, 2]))
    }

    @Test func typingBeyondWhatMayWaitIsReportedNotDropped() async throws {
        let (session, _, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.inputFaults = [.hold] }
        let most = Data(count: TerminalInputQueue.limit)
        try await session.send(most)
        try await eventually { await host.terminals.inputSeqs == [1] }
        await #expect(throws: TerminalError.inputFull) { try await session.send(bytes("x")) }
        await host.dropConnections()
        try await eventually { await typed(session.id) == most }
        try await session.send(bytes("x"))
        try await eventually { await typed(session.id) == most + bytes("x") }
    }

    @Test(arguments: [true, false])
    func closingWorksWhileInputIsFullOrInFlight(full: Bool) async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.inputFaults = full ? Array(repeating: .full, count: 100) : [.hold] }
        try await session.send(bytes("x"))
        try await eventually { await !host.terminals.inputSeqs.isEmpty }
        try await session.close()
        #expect(await rest(of: &events) == [.ended(.closed(.closed))])
    }

    @Test func anAttachOnTheSameConnectionPassesOverOldOutput() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.printed(bytes("seen"), in: session.id)
        #expect(await output(4, from: &events) == bytes("seen"))
        await session.drew(upTo: 4)
        await host.setTerminals { $0.inputFaults = [.refuse("Not now")] }
        try await session.send(bytes("x"))
        #expect(await events.next() == .paused(.refused("Not now")))

        // Sent on this connection before the reply, at offsets that would otherwise show as a gap.
        let id = session.id
        await host.setTerminals { $0.beforeAttachReply = [FakeHost.output(id, 4, Data("old".utf8)), FakeHost.output(id, 90, Data("older".utf8))] }
        await session.reattach()
        #expect(await through(.attached, &events) == [.reattaching, .attached])
        await host.printed(bytes("new"), in: session.id)
        #expect(await events.next() == .output(TerminalOutput(offset: 4, bytes: TerminalBytes(bytes("new")))))
        try await eventually { await typed(session.id) == bytes("x") }
        #expect(await host.terminals.froms == [4])
        #expect(signer.messages.count == 1)
    }

    @Test func refusedInputStillHearsTheEnding() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.inputFaults = [.refuse("No")] }
        try await session.send(bytes("x"))
        #expect(await events.next() == .paused(.refused("No")))
        await host.endTerminal(session.id, reason: "revoked")
        #expect(await rest(of: &events) == [.ended(.closed(.revoked))])
    }

    @Test func refusedInputPausesOnceAndIsKept() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.inputFaults = [.refuse("Not now")] }
        try await session.send(bytes("x"))
        #expect(await events.next() == .paused(.refused("Not now")))
        await #expect(throws: TerminalError.notAttached) { try await session.send(bytes("y")) }
        _ = try await terminals.status()
        #expect(await host.terminals.inputSeqs == [1])
        await session.reattach()
        // No second pause came before it.
        #expect(await through(.attached, &events) == [.reattaching, .attached])
        try await session.send(bytes("y"))
        try await eventually { await typed(session.id) == bytes("xy") }
    }

    // MARK: - Output across drops

    @Test func replayContinuesExactlyAtTheOffset() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.printed(bytes("one "), in: session.id)
        #expect(await output(4, from: &events) == bytes("one "))
        await session.drew(upTo: 4)
        await host.dropConnections(thenPrint: bytes("two "), in: session.id)
        var seen = await through(.attached, &events)
        #expect(await output(4, from: &events) == bytes("two "))
        await host.printed(bytes("three"), in: session.id)
        #expect(await output(5, from: &events) == bytes("three"))
        #expect(await host.terminals.froms == [4])
        seen.removeAll { $0 == .reattaching || $0 == .attached }
        #expect(seen.isEmpty)
    }

    @Test func aLaterFromReportsTheGap() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.printed(bytes("seen"), in: session.id)
        #expect(await output(4, from: &events) == bytes("seen"))
        let flood = Data((0..<FakeTerminals.ringLimit + 100).map { UInt8(truncatingIfNeeded: $0) })
        await host.dropConnections(thenPrint: flood, in: session.id)
        let seen = await through(.attached, &events)
        #expect(seen.filter { if case .lost = $0 { true } else { false } } == [.lost(100)])
        #expect(await output(FakeTerminals.ringLimit, from: &events) == flood.dropFirst(100))
    }

    @Test func repeatedOutputIsTrimmedAndOtherTerminalsIgnored() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        func send(_ id: String, _ offset: Int, _ text: String) async {
            let json = #"{"terminal_output":{"terminal_id":"\#(id)","offset":\#(offset),"bytes":"\#(bytes(text).base64EncodedString())"}}"#
            await host.sendRaw(json, to: session.id)
        }
        await send(session.id, 0, "abc")
        await send("another", 3, "zzz")
        await send(session.id, 1, "bcd")
        await send(session.id, 0, "ab")
        await send(session.id, 6, "g")
        func shown(_ offset: UInt64, _ text: String) -> TerminalSession.Event {
            .output(TerminalOutput(offset: offset, bytes: TerminalBytes(bytes(text))))
        }
        #expect(await events.next() == shown(0, "abc"))
        #expect(await events.next() == shown(3, "d"))
        #expect(await events.next() == .lost(2))
        #expect(await events.next() == shown(6, "g"))
    }

    // MARK: - Acks

    @Test func acksNeverRunAheadOfWhatWasDrawn() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.printed(Data(count: FakeTerminals.window + 10), in: session.id)
        _ = await output(FakeTerminals.window, from: &events)
        // Nothing is drawn yet, so nothing is acknowledged and the host sends no more.
        _ = try await connection.request(PingCommand())
        #expect(await host.terminals.acks.isEmpty)

        await session.drew(upTo: 1000)
        try await eventually { await host.terminals.acks == [1000] }
        #expect(await output(10, from: &events).count == 10)
        await session.drew(upTo: 500)
        // The view cannot have drawn what never came.
        await session.drew(upTo: UInt64.max)
        try await eventually { await host.terminals.acks == [1000, UInt64(FakeTerminals.window + 10)] }
    }

    @Test func anAttachStartsTheAcksAtItsFrom() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.printed(bytes("0123456789"), in: session.id)
        _ = await output(10, from: &events)
        await session.drew(upTo: 6)
        try await eventually { await host.terminals.acks == [6] }
        await host.dropConnections()
        _ = await through(.attached, &events)
        // It asks from what was drawn, and what it already has does not show again.
        #expect(await host.terminals.froms == [6])
        await host.printed(bytes("ab"), in: session.id)
        #expect(await events.next() == .output(TerminalOutput(offset: 10, bytes: TerminalBytes(bytes("ab")))))
        await session.drew(upTo: 6)
        await session.drew(upTo: 12)
        try await eventually { await host.terminals.acks == [6, 12] }
    }

    @Test func aStalledViewOnAFlappingLinkIsGivenABoundedAmount() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        let flood = Data(repeating: 7, count: FakeTerminals.ringLimit)
        var given = 0
        var last: UInt64 = 0
        func take(_ event: TerminalSession.Event) {
            guard case .output(let output) = event else { return }
            given += output.data.count
            last = output.end
        }
        for _ in 0..<5 {
            await host.dropConnections(thenPrint: flood, in: session.id)
            for event in await through(.attached, &events) { take(event) }
            // The whole replay comes before the answer to a later command.
            _ = try await terminals.status()
        }
        // Typing still reaches the shell, though nothing is drawn.
        try await session.send(bytes("x"))
        try await eventually { await typed(session.id) == bytes("x") }
        // An attach comes only after all that the one before it gave.
        await host.dropConnections()
        for event in await through(.attached, &events) { take(event) }
        #expect(given > 0)
        #expect(given <= FakeTerminals.ringLimit + FakeTerminals.window)

        // Once the view draws, what it was not given follows, to the newest byte.
        await session.drew(upTo: last)
        while last < UInt64(flood.count * 5), let event = await events.next() {
            take(event)
            await session.drew(upTo: last)
        }
        await host.printed(bytes("new"), in: session.id)
        #expect(await output(3, from: &events) == bytes("new"))
    }

    /// Received 1 MiB and drew none of it when the link dropped; the host replays it in steps.
    /// The view draws it all, at once or after a while, and acks it before it is sent again.
    @Test(arguments: [false, true])
    func drawingFarPastTheReplayStillReachesTheEnd(stalls: Bool) async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        let size = FakeTerminals.ringLimit
        await host.dropConnections(thenPrint: Data(repeating: 7, count: size), in: session.id)
        #expect(await output(size, from: &events).count == size)
        await host.setTerminals { $0.replaysInSteps = true }
        await host.dropConnections()
        _ = await through(.attached, &events)
        #expect(await host.terminals.froms == [0, 0])
        if stalls {
            _ = try await terminals.status()
            try await Task.sleep(for: .milliseconds(50))
            #expect(await host.terminals.acks.isEmpty)
        }
        await session.drew(upTo: UInt64(size))
        let more = Data(repeating: 8, count: size)
        await host.printed(more, in: session.id)
        var shown = 0
        while shown < more.count, let event = await events.next() {
            guard case .output(let output) = event else { continue }
            shown += output.data.count
            await session.drew(upTo: output.end)
        }
        #expect(shown == more.count)
        // Nothing beyond what was ever sent was acknowledged, and the last byte was.
        try await eventually { await host.terminals.acks.last == UInt64(size * 2) }
        #expect(await host.terminals.refusedAcks == 0)
    }

    @Test func aRefusedAckIsNeverTheLast() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.ackRefusals = 2 }
        await host.printed(Data(count: FakeTerminals.window + 10), in: session.id)
        _ = await output(FakeTerminals.window, from: &events)
        // Nothing more is drawn or sent until the host takes this one.
        await session.drew(upTo: UInt64(FakeTerminals.window))
        #expect(await output(10, from: &events).count == 10)
        #expect(await host.terminals.acks == Array(repeating: UInt64(FakeTerminals.window), count: 3))
    }

    // MARK: - Token and signature

    @Test func aReconnectUsesTheTokenWithoutASignature() async throws {
        var (_, events, connection) = try await open()
        defer { connection.close() }
        for _ in 0..<3 {
            await host.dropConnections()
            _ = await through(.attached, &events)
        }
        #expect(signer.messages.count == 1)
    }

    @Test func aRefusedTokenLeadsToOneSignature() async throws {
        var (_, events, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.now += .seconds(301) }
        await host.dropConnections()
        let seen = await through(.attached, &events)
        #expect(seen.count { $0 == .askingFaceID } == 1)
        #expect(signer.messages.count == 2)
        // The signed attach gave a new token, so the next drop asks nothing.
        await host.dropConnections()
        _ = await through(.attached, &events)
        #expect(signer.messages.count == 2)
    }

    @Test func aRefusedSignatureTooPausesRatherThanAskingAgain() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        let key = signer.publicKey
        await host.setTerminals {
            $0.now += .seconds(301)
            $0.key = SoftwareSigner().publicKey
        }
        await host.dropConnections()
        _ = await through(.paused(.faceIDNeeded), &events)
        // A drop while paused asks nothing either.
        await host.dropConnections()
        try await Task.sleep(for: .milliseconds(100))
        #expect(signer.messages.count == 2)

        await host.setTerminals { $0.key = key }
        await session.reattach()
        _ = await through(.attached, &events)
        #expect(signer.messages.count == 3)
    }

    /// The clock runs as while the app is suspended.
    @Test func comingBackToTheForegroundWithinFiveMinutesAsksNothing() async throws {
        var (_, events, connection) = try await open()
        defer { connection.close() }
        for minute in 1...4 {
            await host.setTerminals { $0.now = .seconds(minute * 60 + 59) }
            // The connection died while suspended; nothing noticed until the app came back.
            await host.set(ignoresPings: true)
            connection.reconnectNow()
            _ = await through(.reattaching, &events)
            await host.set(ignoresPings: false)
            _ = await through(.attached, &events)
        }
        #expect(signer.messages.count == 1)
    }

    @Test func aNetworkNotAllowedPausesWithoutFaceIDAndTriesOnTheNextConnection() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        let words = "Connect to your VPN to use Terminal on Studio Mac"
        await host.setTerminals { $0.networkAllowed = false }
        await host.dropConnections()
        _ = await through(.paused(.networkNotAllowed(words)), &events)
        // It does not try again by itself on this connection.
        let attaches = await host.commands.count { $0 == "terminal_attach" }
        try await Task.sleep(for: .milliseconds(100))
        #expect(await host.commands.count { $0 == "terminal_attach" } == attaches)
        await session.reattach()
        _ = await through(.paused(.networkNotAllowed(words)), &events)

        await host.setTerminals { $0.networkAllowed = true }
        await host.dropConnections()
        _ = await through(.attached, &events)
        #expect(signer.messages.count == 1)
    }

    @Test func aNetworkNotAllowedNeverAsksFaceIDWithoutAToken() async throws {
        let connection = await connect()
        defer { connection.close() }
        await host.setTerminals { $0.networkAllowed = false }
        let words = "Connect to your VPN to use Terminal on Studio Mac"
        await #expect(throws: ConnectionError.commandFailed(words)) { try await terminals.open(signer: signer, size: size) }
        let session = try terminals.attach(to: "t", signer: signer, size: size)
        var events = session.events.makeAsyncIterator()
        _ = await through(.paused(.networkNotAllowed(words)), &events)
        #expect(signer.messages.isEmpty)
    }

    @Test func devicesAreListedAndCutOff() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        let second = try await terminals.open(signer: signer, size: size)
        let devices = try await terminals.devices()
        #expect(devices.map(\.deviceID) == [device.id])
        #expect(devices.first?.enabled == true)
        #expect(Set(devices.first?.sessions.map(\.terminalID) ?? []) == [session.id, second.id])

        try await terminals.stop(session.id, of: device.id)
        #expect(await rest(of: &events) == [.ended(.closed(.stopped))])
        try await terminals.turnOff(device: device.id)
        var others = second.events.makeAsyncIterator()
        #expect(await rest(of: &others) == [.attached, .ended(.closed(.revoked))])
        #expect(await host.terminals.turnedOff.map(\.device) == [device.id.hex, device.id.hex])
        #expect(await host.terminals.turnedOff.map(\.terminal) == [session.id, nil])
    }

    @Test func aCancelledFaceIDPauses() async throws {
        var (_, events, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.now += .seconds(301) }
        signer.cancel(true)
        await host.dropConnections()
        _ = await through(.paused(.faceIDNeeded), &events)
        #expect(signer.messages.count == 2)
    }

    @Test func aDropWhileFaceIDIsAskedPauses() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.now += .seconds(301) }
        signer.whileAsking { [host] in await host.dropConnections() }
        await host.dropConnections()
        _ = await through(.paused(.faceIDNeeded), &events)
        #expect(signer.messages.count == 2)
        signer.whileAsking(nil)
        await session.reattach()
        _ = await through(.attached, &events)
        #expect(signer.messages.count == 3)
    }

    @Test func anotherRefusalPausesWithTheHostsWords() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.attachRefusal = "Close another terminal first" }
        await host.dropConnections()
        _ = await through(.paused(.refused("Close another terminal first")), &events)
        await session.reattach()
        _ = await through(.attached, &events)
        #expect(signer.messages.count == 1)
    }

    @Test func aRelaunchAttachesWithASignatureAndGoesOnNumbering() async throws {
        let (first, _, connection) = try await open()
        try await first.send(bytes("a"))
        try await eventually { await typed(first.id) == bytes("a") }
        await host.printed(bytes("shown"), in: first.id)
        connection.close()
        await host.dropConnections()

        let again = await connect()
        defer { again.close() }
        let session = try terminals.attach(to: first.id,signer: signer, size: size)
        var events = session.events.makeAsyncIterator()
        #expect(await through(.attached, &events) == [.reattaching, .askingFaceID, .attached])
        #expect(await output(5, from: &events) == bytes("shown"))
        try await session.send(bytes("b"))
        try await eventually { await typed(first.id) == bytes("ab") }
        #expect(await host.terminals.inputSeqs == [1, 2])
    }

    // MARK: - Readers that come and go

    /// Reads events in a task, as a screen does, until `stop` or it is cancelled.
    private func read(_ session: TerminalSession, until stop: TerminalSession.Event? = nil) -> Task<[TerminalSession.Event], Never> {
        Task {
            var seen: [TerminalSession.Event] = []
            for await event in session.events {
                seen.append(event)
                if case .output(let output) = event { await session.drew(upTo: output.end) }
                if event == stop { break }
            }
            return seen
        }
    }

    private func shown(_ offset: UInt64, _ text: String) -> TerminalSession.Event {
        .output(TerminalOutput(offset: offset, bytes: TerminalBytes(bytes(text))))
    }

    @Test func aNewReaderReadsOnAfterOneIsCancelled() async throws {
        let connection = await connect()
        defer { connection.close() }
        let session = try await terminals.open(signer: signer, size: size)
        let first = read(session)
        await host.printed(bytes("one "), in: session.id)
        try await eventually { await host.terminals.acks == [4] }
        first.cancel()
        #expect(await first.value == [.attached, shown(0, "one ")])

        // With no screen, the shell goes on and nothing is lost.
        await host.printed(bytes("two "), in: session.id)
        try await session.send(bytes("x"))
        try await eventually { await typed(session.id) == bytes("x") }
        let again = try terminals.attach(to: session.id, signer: signer, size: size)
        #expect(again === session)
        let ending = TerminalSession.Event.ended(.closed(.exited, exitStatus: 0))
        let second = read(again, until: ending)
        try await eventually { await host.terminals.acks == [4, 8] }
        await host.endTerminal(session.id, reason: "exited", exitStatus: 0)
        #expect(await second.value == [shown(4, "two "), ending])
        #expect(signer.messages.count == 1)
    }

    @Test func anEventIsNeverLostToACancelledReader() async {
        for number in 0..<500 {
            let events = TerminalEvents()
            let reader = Task {
                var seen: [TerminalSession.Event] = []
                for await event in events { seen.append(event) }
                return seen
            }
            async let cancelled: Void = reader.cancel()
            events.yield(.lost(UInt64(number)))
            await cancelled
            let seen = await reader.value
            events.yield(.attached)
            events.finish()
            var next = events.makeAsyncIterator()
            let rest = await rest(of: &next)
            #expect(seen + rest == [.lost(UInt64(number)), .attached])
        }
    }

    @Test func aCancelledReaderLeavesWhatWaitsForTheNext() async {
        let events = TerminalEvents()
        events.yield(.attached)
        let iterator = events.makeAsyncIterator()
        let cancelled = Task { [iterator] in
            withUnsafeCurrentTask { $0?.cancel() }
            var iterator = iterator
            return await iterator.next()
        }
        #expect(await cancelled.value == nil)
        var next = events.makeAsyncIterator()
        #expect(await next.next() == .attached)
    }

    @Test func aNewReaderTakesOverFromOneStillReading() async throws {
        let events = TerminalEvents()
        var old = events.makeAsyncIterator()
        events.yield(.attached)
        #expect(await old.next() == .attached)
        let waiting = Task { [old] in
            var old = old
            return await old.next()
        }
        var new = events.makeAsyncIterator()
        #expect(await waiting.value == nil)
        events.yield(.reattaching)
        #expect(await old.next() == nil)
        #expect(await new.next() == .reattaching)
        old = new
        events.finish()
        #expect(await old.next() == nil)
    }

    // MARK: - Output passed over before an ending

    /// A session whose view drew nothing of `given`, and was then not given `passed` more.
    private func behind() async throws -> (session: TerminalSession, events: Events, connection: RemoteHostConnection, given: UInt64, passed: UInt64) {
        var (session, events, connection) = try await open()
        let ring = FakeTerminals.ringLimit
        var given: UInt64 = 0
        for _ in 0..<2 {
            await host.dropConnections(thenPrint: Data(repeating: 7, count: ring), in: session.id)
            for event in await through(.attached, &events) { if case .output(let output) = event { given = output.end } }
            _ = try await terminals.status()
        }
        // The second replay, up to what may be held: the rest of it was passed over.
        let held = UInt64(ring + FakeTerminals.window)
        while given < held, let event = await events.next() {
            if case .output(let output) = event { given = output.end }
        }
        try #require(given == held)
        return (session, events, connection, given, UInt64(ring * 2) - given)
    }

    @Test func outputPassedOverIsLostBeforeAnEnding() async throws {
        var (session, events, connection, _, passed) = try await behind()
        defer { connection.close() }
        await host.endTerminal(session.id, reason: "exited", exitStatus: 7)
        #expect(await rest(of: &events) == [.lost(passed), .ended(.closed(.exited, exitStatus: 7))])
    }

    @Test func outputPassedOverIsLostBeforeAnEndingWhileAway() async throws {
        var (session, events, connection, _, passed) = try await behind()
        defer { connection.close() }
        await host.dropConnections(thenEnd: session.id, reason: "exited", exitStatus: 7)
        #expect(await rest(of: &events) == [.reattaching, .lost(passed), .ended(.closed(.exited, exitStatus: 7))])
    }

    @Test func outputPassedOverIsLostBeforeAnEndingDuringTheNextAttach() async throws {
        var (session, events, connection, given, passed) = try await behind()
        defer { connection.close() }
        await host.setTerminals { $0.endsBeforeAttach = ("exited", 7) }
        await session.drew(upTo: given)
        #expect(await rest(of: &events) == [.reattaching, .lost(passed), .ended(.closed(.exited, exitStatus: 7))])
    }

    @Test func outputPassedOverIsLostWhenTheConnectionStops() async throws {
        var (_, events, connection, _, passed) = try await behind()
        connection.close()
        #expect(await rest(of: &events) == [.reattaching, .lost(passed), .ended(.connectionStopped(.closed))])
    }

    /// Output the host sent to an attachment already given up, which no attach then replays.
    @Test func outputDiscardedBetweenAttachmentsIsLostBeforeAnEnding() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.inputFaults = [.refuse("Not now")] }
        try await session.send(bytes("x"))
        #expect(await events.next() == .paused(.refused("Not now")))
        let id = session.id
        await host.setTerminals {
            $0.beforeAttachReply = [FakeHost.output(id, 0, Data("unseen".utf8))]
            $0.endsBeforeAttach = ("exited", 7)
        }
        await session.reattach()
        #expect(await rest(of: &events) == [.reattaching, .lost(6), .ended(.closed(.exited, exitStatus: 7))])
    }

    /// Paused for Face ID on a link where the host still counts an earlier attachment as attached.
    private func pausedOnALiveLink() async throws -> (session: TerminalSession, events: Events, connection: RemoteHostConnection) {
        var (session, events, connection) = try await open()
        await host.setTerminals {
            $0.inputFaults = [.refuse("Not now")]
            $0.now += .seconds(301)
        }
        try await session.send(bytes("x"))
        #expect(await events.next() == .paused(.refused("Not now")))
        signer.cancel(true)
        await session.reattach()
        _ = await through(.paused(.faceIDNeeded), &events)
        signer.cancel(false)
        return (session, events, connection)
    }

    /// The inbox kept for a paused session's next attach is the one `open` made, or an attach's.
    @Test(arguments: [true, false])
    func aPausedSessionHoldsNothingOfAnotherTerminal(openedHere: Bool) async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        let other = try await terminals.open(signer: signer, size: size)
        let reading = read(other)
        defer { reading.cancel() }
        if !openedHere {
            await host.dropConnections()
            _ = await through(.attached, &events)
            try await eventually { await host.terminals.sessions[other.id]?.channel != nil }
        }
        await host.setTerminals {
            $0.inputFaults = [.refuse("Not now")]
            $0.now += .seconds(301)
        }
        try await session.send(bytes("x"))
        _ = await through(.paused(.refused("Not now")), &events)
        signer.cancel(true)
        await session.reattach()
        _ = await through(.paused(.faceIDNeeded), &events)

        // Drawn and acknowledged by the other session, so the host never holds it back.
        let total = FakeTerminals.window * 4
        for _ in 0..<8 { await host.printed(Data(count: total / 8), in: other.id) }
        try await eventually { await host.terminals.acks.last == UInt64(total) }
        let inbox = try #require(await session.keptInbox)
        inbox.stop()
        var held = 0
        for await case .message in inbox.items { held += 1 }
        #expect(held == 0)
    }

    /// What happens between an ending that came while paused and the next attach.
    enum Between: CaseIterable { case nothing, drop }

    @Test(arguments: Between.allCases)
    func anEndingBetweenAttachesKeepsItsReason(_ between: Between) async throws {
        var (session, events, connection) = try await pausedOnALiveLink()
        defer { connection.close() }
        await host.endTerminal(session.id, reason: "exited", exitStatus: 7)
        _ = try await connection.request(PingCommand())
        if between == .drop {
            await host.dropConnections()
            try await eventually { (try? await connection.request(PingCommand())) != nil }
        }
        await session.reattach()
        #expect(await rest(of: &events).last == .ended(.closed(.exited, exitStatus: 7)))
    }

    @Test func anEndingBetweenARefusedAttachAndItsStatusKeepsItsReason() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.inputFaults = [.refuse("Not now")] }
        try await session.send(bytes("x"))
        #expect(await events.next() == .paused(.refused("Not now")))
        let id = session.id
        await host.setTerminals {
            $0.attachRefusal = "Not yet"
            $0.endsBeforeStatus = id
        }
        await session.reattach()
        #expect(await rest(of: &events) == [.reattaching, .ended(.closed(.exited, exitStatus: 7))])
    }

    @Test func anEndingWhilePausedOutlivesTheConnection() async throws {
        var (session, events, connection) = try await pausedOnALiveLink()
        await host.endTerminal(session.id, reason: "exited", exitStatus: 7)
        _ = try await connection.request(PingCommand())
        connection.close()
        #expect(await rest(of: &events) == [.ended(.closed(.exited, exitStatus: 7))])
    }

    /// The ending races the moment one attachment is given up for the next.
    @Test func anEndingThatRacesAReattachKeepsItsReason() async throws {
        let connection = await connect()
        defer { connection.close() }
        for _ in 0..<200 {
            let session = try await terminals.open(signer: signer, size: size)
            var events = session.events.makeAsyncIterator()
            await host.setTerminals { $0.inputFaults = [.refuse("Not now")] }
            try await session.send(bytes("x"))
            _ = await through(.paused(.refused("Not now")), &events)
            async let ended: Void = host.endTerminal(session.id, reason: "exited", exitStatus: 7)
            await session.reattach()
            await ended
            #expect(await rest(of: &events).last == .ended(.closed(.exited, exitStatus: 7)))
        }
    }

    // MARK: - Endings

    @Test(arguments: [
        ("exited", TerminalEndReason.exited), ("closed", .closed), ("stopped", .stopped), ("revoked", .revoked),
        ("away_too_long", .awayTooLong), ("host_quit", .hostQuit), ("taken_over", .takenOver),
        ("not_invented_yet", .unknown)
    ])
    func eachEndingIsSurfacedOnceAfterTheLastOutput(reason: String, expected: TerminalEndReason) async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.printed(bytes("bye"), in: session.id)
        let closed = #"{"terminal_closed":{"terminal_id":"\#(session.id)","reason":"\#(reason)","exit_status":3}}"#
        await host.sendRaw(closed, to: session.id)
        await host.sendRaw(closed, to: session.id)
        await host.dropConnections()
        let seen = await rest(of: &events)
        #expect(seen == [
            .output(TerminalOutput(offset: 0, bytes: TerminalBytes(bytes("bye")))),
            .ended(.closed(expected, exitStatus: expected == .exited ? 3 : nil))
        ])
    }

    /// The host drops what it read for every ending but `exited` and `closed`, and those may have
    /// printed nothing either.
    @Test(arguments: [
        ("exited", TerminalEndReason.exited), ("closed", .closed), ("stopped", .stopped), ("revoked", .revoked),
        ("away_too_long", .awayTooLong), ("host_quit", .hostQuit), ("taken_over", .takenOver), ("not_invented_yet", .unknown)
    ], [false, true])
    func anEndingNeedsNoOutputBeforeIt(_ ending: (String, TerminalEndReason), afterSome: Bool) async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        if afterSome {
            await host.printed(bytes("some"), in: session.id)
            #expect(await output(4, from: &events) == bytes("some"))
        }
        await host.sendRaw(#"{"terminal_closed":{"terminal_id":"\#(session.id)","reason":"\#(ending.0)","exit_status":null}}"#, to: session.id)
        // No output is called lost that the phone was never told of.
        #expect(await rest(of: &events) == [.ended(.closed(ending.1))])
    }

    /// An ending that came before the attach was answered is not this attachment's, and must not
    /// stand in the way of the one that is.
    @Test func theEndingAfterAnAttachThatPassedOverOneIsHeard() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.inputFaults = [.refuse("Not now")] }
        try await session.send(bytes("x"))
        #expect(await events.next() == .paused(.refused("Not now")))
        let id = session.id
        await host.setTerminals { $0.beforeAttachReply = [FakeHost.closed(id, "taken_over", nil)] }
        await session.reattach()
        _ = await through(.attached, &events)
        await host.endTerminal(id, reason: "exited", exitStatus: 4)
        #expect(await rest(of: &events) == [.ended(.closed(.exited, exitStatus: 4))])
    }

    @Test func aSessionTakenOverIsNotTakenBack() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.takeOver(session.id)
        #expect(await rest(of: &events) == [.ended(.closed(.takenOver))])
        await #expect(throws: TerminalError.notAttached) { try await session.send(bytes("x")) }
        _ = try await connection.request(PingCommand())
        #expect(await host.commands.count { $0 == "terminal_attach" || $0 == "terminal_input" } == 0)
    }

    @Test func anEndingWhileAwayIsLearntWhenAttaching() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.dropConnections(thenEnd: session.id, reason: "stopped")
        let seen = await rest(of: &events)
        #expect(seen.filter { if case .ended = $0 { true } else { false } } == [.ended(.closed(.stopped))])
        #expect(signer.messages.count == 1)
    }

    @Test(arguments: [true, false])
    func anEndingWhileAwayTellsItsExitStatus(tokenExpired: Bool) async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        if tokenExpired { await host.setTerminals { $0.now += .seconds(301) } }
        await host.dropConnections(thenEnd: session.id, reason: "exited", exitStatus: 7)
        #expect(await rest(of: &events).last == .ended(.closed(.exited, exitStatus: 7)))
        #expect(signer.messages.count == (tokenExpired ? 2 : 1))
    }

    /// The ending went out on a connection that died before it arrived.
    @Test func anEndingLostWithTheConnectionIsStillAnEnding() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        let id = session.id
        await host.setTerminals { $0.sessions[id] = nil }
        signer.whileAsking(nil)
        await host.dropConnections()
        #expect(await rest(of: &events).last == .ended(.closed(.unknown)))
    }

    @Test func anEndingTheHostForgotIsJustAnEnding() async throws {
        let connection = await connect()
        defer { connection.close() }
        let session = try terminals.attach(to: "gone",signer: signer, size: size)
        var events = session.events.makeAsyncIterator()
        #expect(await rest(of: &events) == [.reattaching, .askingFaceID, .ended(.closed(.unknown))])
    }

    @Test func closingEndsTheShellOnce() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        try await session.close()
        try await session.close()
        #expect(await rest(of: &events) == [.ended(.closed(.closed))])
        #expect(await host.terminals.sessions.isEmpty)
    }

    @Test func closingWhilePausedEndsTheShell() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.attachRefusal = "Not now" }
        await host.dropConnections()
        _ = await through(.paused(.refused("Not now")), &events)
        try await session.close()
        #expect(await rest(of: &events) == [.ended(.closed(.closed))])
        #expect(await host.terminals.sessions.isEmpty)
    }

    @Test func aConnectionStoppedForGoodEndsIt() async throws {
        var (_, events, connection) = try await open()
        connection.close()
        let seen = await rest(of: &events)
        #expect(seen.filter { if case .ended = $0 { true } else { false } } == [.ended(.connectionStopped(.closed))])
        #expect(seen.last == .ended(.connectionStopped(.closed)))
    }

    /// How a connection stops for good, and what a session then ends with.
    enum Stop: CaseIterable, Sendable {
        case closed, removed
        var error: ConnectionError { self == .closed ? .closed : .unpaired }
    }

    private func stop(_ connection: RemoteHostConnection, _ stop: Stop) async {
        switch stop {
        case .closed: connection.close()
        case .removed: await host.remove(device.id)
        }
    }

    @Test(arguments: Stop.allCases, [true, false])
    func aPausedSessionEndsWhenItsConnectionStops(_ how: Stop, refused: Bool) async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        if refused {
            await host.setTerminals { $0.attachRefusal = "Not now" }
        } else {
            await host.setTerminals { $0.now += .seconds(301) }
            signer.cancel(true)
        }
        await host.dropConnections()
        _ = await through(.paused(refused ? .refused("Not now") : .faceIDNeeded), &events)
        await stop(connection, how)
        #expect(await rest(of: &events) == [.ended(.connectionStopped(how.error))])
        // Nothing it held is taken up again.
        await #expect(throws: TerminalError.notAttached) { try await session.send(bytes("x")) }
        await session.reattach()
        #expect(await session.holdsNothing)
    }

    @Test(arguments: Stop.allCases, [true, false])
    func aSessionAskingFaceIDEndsWhenItsConnectionStops(_ how: Stop, cancels: Bool) async throws {
        let connection = await connect()
        defer { connection.close() }
        let (released, release) = AsyncStream<Void>.makeStream()
        var session: TerminalSession? = try await terminals.open(signer: signer, size: size)
        var events = try #require(session).events.makeAsyncIterator()
        await host.setTerminals {
            $0.now += .seconds(301)
            $0.inputFaults = [.hold]
        }
        signer.cancel(cancels)
        signer.whileAsking { for await _ in released {} }
        try await session?.send(bytes("hunter2"))
        try await eventually { await host.terminals.inputSeqs == [1] }
        await host.dropConnections()
        _ = await through(.askingFaceID, &events)
        await stop(connection, how)
        // At once, while the prompt still shows.
        #expect(await rest(of: &events) == [.ended(.connectionStopped(how.error))])
        #expect(await session?.holdsNothing == true)

        let attaches = await host.commands.count { $0 == "terminal_attach" }
        weak let gone = session
        session = nil
        release.finish()
        try await eventually { gone == nil }
        #expect(await host.commands.count { $0 == "terminal_attach" } == attaches)
    }

    @Test func aDeviceRemovedWithInputInFlightIsNotARefusal() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.inputFaults = [.hold] }
        try await session.send(bytes("x"))
        try await eventually { await host.terminals.inputSeqs == [1] }
        await host.remove(device.id)
        #expect(await rest(of: &events) == [.reattaching, .ended(.connectionStopped(.unpaired))])
    }

    @Test func aShellHasOneSession() async throws {
        var (session, events, connection) = try await open()
        defer { connection.close() }
        let first = try terminals.attach(to: session.id, signer: signer, size: size)
        let second = try terminals.attach(to: session.id, signer: signer, size: size)
        #expect(first === session && second === session)
        for character in "abcdefgh" {
            try await (character.asciiValue! % 2 == 0 ? first : second).send(bytes(String(character)))
        }
        try await eventually { await typed(session.id) == bytes("abcdefgh") }
        #expect(signer.messages.count == 1)

        await host.takeOver(session.id)
        #expect(await rest(of: &events) == [.ended(.closed(.takenOver))])
        let next = try terminals.attach(to: session.id, signer: signer, size: size)
        #expect(next !== session)
        #expect(try terminals.attach(to: session.id, signer: signer, size: size) === next)
    }

    @Test func aRelaunchedShellAttachedTwiceTypesOnce() async throws {
        let (opened, _, old) = try await open()
        old.close()
        await host.dropConnections()
        let connection = await connect()
        defer { connection.close() }
        let first = try terminals.attach(to: opened.id, signer: signer, size: size)
        let second = try terminals.attach(to: opened.id, signer: signer, size: size)
        #expect(first !== opened && first === second)
        var events = first.events.makeAsyncIterator()
        _ = await through(.attached, &events)
        try await first.send(bytes("one "))
        try await second.send(bytes("two"))
        try await eventually { await typed(opened.id) == bytes("one two") }
    }

    @Test func aRemovedDeviceEndsIt() async throws {
        var (_, events, _) = try await open()
        await host.remove(device.id)
        #expect(await rest(of: &events).last == .ended(.connectionStopped(.unpaired)))
    }

    @Test func aSessionPrintsNothingItHolds() async throws {
        let (session, _, connection) = try await open()
        defer { connection.close() }
        await host.setTerminals { $0.inputFaults = [.hold] }
        try await session.send(bytes("hunter2"))
        expectNothing(of: "hunter2", in: session)
    }
}
