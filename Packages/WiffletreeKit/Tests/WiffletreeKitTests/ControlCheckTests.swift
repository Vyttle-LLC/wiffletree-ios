import Foundation
import Testing
@testable import WiffletreeKit

private let faceIDNeeded = "\"face_id_needed\""
private let refusedForFaceID = ConnectionError.refused(FakeControl.words, .faceIDNeeded)

/// The check: prompted for a tap alone, once, and the change sent once more.
@Suite(.timeLimit(.minutes(1)))
struct ControlCheckTests: Sendable {
    private let bench = ControlBench()

    private func send(_ connection: RemoteHostConnection, id: String = "m1", tap: ControlTap = ControlTap()) async throws -> Message {
        try await connection.request(SendCommand(id: id, recipient: "c1", body: "Hi"), from: tap)
    }

    // MARK: - Once, and as it was

    @Test func aTappedChangeIsCheckedAndSentOnceMoreAsItWas() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        #expect(try await send(connection).id == "m1")
        let sends = await bench.received("send")
        #expect(sends.count == 2 && Set(sends).count == 1)
        #expect(bench.prompts == 1)
        #expect(await bench.host.control.ran == ["send"])
        #expect(await bench.host.control.messages == ["m1": "Hi"])
        // Covered by the same check: no prompt, and one send.
        _ = try await send(connection, id: "m2")
        #expect(bench.prompts == 1)
        #expect(await bench.count("send") == 3)
    }

    @Test func whileTheSwitchIsOffNothingPrompts() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        await bench.host.turnSwitch(false)
        _ = try await send(connection)
        #expect(bench.prompts == 0)
        #expect(await bench.count("send") == 1)
    }

    @Test func aSecondRefusalIsAnErrorAndNothingPromptsAgain() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        await bench.host.fault("send", .refuse(FakeControl.words, code: faceIDNeeded), .refuse(FakeControl.words, code: faceIDNeeded))
        let tap = ControlTap()
        await #expect(throws: refusedForFaceID) { try await send(connection, tap: tap) }
        #expect(bench.prompts == 1)
        #expect(await bench.count("send") == 2)
        #expect(await bench.host.control.ran.isEmpty)
    }

    @Test func aTapThatPromptedDoesNotPromptAgain() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let tap = ControlTap()
        _ = try await send(connection, tap: tap)
        await bench.host.setControl { $0.now += FakeControl.life }
        await #expect(throws: refusedForFaceID) { try await send(connection, id: "m2", tap: tap) }
        #expect(bench.prompts == 1)
        // Another tap does.
        _ = try await send(connection, id: "m2")
        #expect(bench.prompts == 2)
    }

    // MARK: - No prompt

    @Test func anUntappedRequestNeverPrompts() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        await #expect(throws: refusedForFaceID) { try await connection.request(SendCommand(id: "m1", recipient: "c1", body: "Hi")) }
        #expect(bench.prompts == 0)
        #expect(await bench.count("send") == 1)
        #expect(await bench.count("control_nonce") == 0)
    }

    /// A read is not a `ChangeCommand`, so none can be sent with a tap.
    @Test func noReadPromptsWhateverTheHostAnswers() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let refusal = FakeControl.Fault.refuse(FakeControl.words, code: faceIDNeeded)
        await bench.host.fault("list_folder", refusal)
        await bench.host.fault("snapshot", refusal)
        await #expect(throws: refusedForFaceID) { try await connection.request(ListFolderCommand(path: "/Users/x")) }
        await #expect(throws: refusedForFaceID) { try await connection.request(SnapshotCommand()) }
        let reads: [any HostCommand] = [ListFolderCommand(path: "/"), SnapshotCommand(), PingCommand(), QuotasCommand(), UsageCommand(days: 7)]
        #expect(!reads.contains { $0 is any ChangeCommand })
        #expect(bench.prompts == 0)
        #expect(await bench.count("list_folder") == 1)
    }

    @Test func aDeviceThatIsNotSetUpIsNotPrompted() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        await bench.host.setControl { $0.key = nil }
        await #expect(throws: ConnectionError.refused(FakeControl.notSetUpWords, .faceIDNotSetUp)) { try await send(connection) }
        #expect(bench.prompts == 0)
        #expect(await bench.count("send") == 1)
    }

    /// Acted on by the code alone: the words say Face ID is needed in each.
    @Test(arguments: [nil, "null", "\"from_the_future\"", "\"FACE_ID_NEEDED\"", "\"\"", "7", "{}", "[\"face_id_needed\"]"] as [String?])
    func anyOtherCodeIsAPlainError(_ code: String?) async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        await bench.host.fault("send", .refuse(FakeControl.words, code: code))
        await #expect(throws: ConnectionError.commandFailed(FakeControl.words)) { try await send(connection) }
        #expect(bench.prompts == 0)
        #expect(await bench.count("send") == 1)
    }

    /// And the code alone is enough, whatever the words.
    @Test func theCodePromptsWhateverTheWords() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        await bench.host.fault("send", .refuse("Something else", code: faceIDNeeded))
        _ = try await send(connection)
        #expect(bench.prompts == 1)
    }

    @Test func aHostThatDoesNotOfferTheCheckIsNeverPromptedFor() async throws {
        let connection = await bench.connect(capabilities: ["events"])
        defer { connection.close() }
        await bench.host.setControl { $0.required = true; $0.key = Data(count: 65) }
        await #expect(throws: ConnectionError.commandFailed(FakeControl.words)) { try await send(connection) }
        #expect(bench.prompts == 0)
        // Nor is anything of Face ID sent: no status, setup, recovery or forgetting.
        let code = await bench.host.openControlSetup(for: bench.device.id)
        await #expect(throws: ConnectionError.controlNotOffered) { _ = try await bench.access.status() }
        await #expect(throws: ConnectionError.controlNotOffered) { _ = try await bench.access.setUp(scanned: code) }
        await #expect(throws: ConnectionError.controlNotOffered) { _ = try await bench.access.recover(typed: "TMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-YR") }
        await #expect(throws: ConnectionError.controlNotOffered) { try await bench.access.forget(from: ControlTap()) }
        await #expect(throws: ConnectionError.controlNotOffered) { 
            try await connection.controlLink().controlRequest(ControlNonceCommand(), within: .seconds(5))
        }
        #expect(await !bench.host.commands.contains { $0.hasPrefix("control_") })
        #expect(bench.keyring.made.isEmpty)
    }

    /// Even one that says it offers the check, and answers the code.
    @Test func aViewOnlyDeviceIsNeverPrompted() async throws {
        let connection = await bench.connect(level: .viewOnly)
        defer { connection.close() }
        await #expect(throws: ConnectionError.commandFailed("View only: Studio Mac refuses changes from this device")) { try await send(connection) }
        await bench.host.fault("send", .refuse(FakeControl.words, code: faceIDNeeded))
        await #expect(throws: ConnectionError.commandFailed(FakeControl.words)) { try await send(connection) }
        #expect(bench.prompts == 0)
        #expect(await !bench.host.commands.contains { $0.hasPrefix("control_") })
    }

    @Test func theDemoNeverPromptsNorOffersTheCheck() async throws {
        let demo = DemoHostConnection()
        defer { demo.close() }
        #expect(!DemoHostConnection.capabilities.contains("control-check"))
        let tap = ControlTap()
        let command = SendCommand(id: "m", recipient: DemoID.tideCoordinator, body: "Hi")
        let connection: any HostConnection = demo
        #expect(try await connection.request(command, from: tap).id == "m")
        await #expect(throws: DemoHostConnection.notAvailable) { try await connection.request(AnyChange(), from: tap) }
        #expect(tap.prompts(), "It was spent")
    }

    @Test func anInactiveAppIsNotPrompted() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        bench.keyring.setActive(false)
        let tap = ControlTap()
        await #expect(throws: refusedForFaceID) { try await send(connection, tap: tap) }
        #expect(bench.prompts == 0)
        #expect(await bench.count("send") == 1)
        // The tap is not spent: it may prompt once the app is active.
        bench.keyring.setActive(true)
        _ = try await send(connection, tap: tap)
        #expect(bench.prompts == 1)
    }

    @Test func aCancelledPromptFailsTheRequestOnceAndChangesNothing() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        bench.keyring.cancel(true)
        await #expect(throws: SoftwareKeyring.Cancelled.self) { try await send(connection) }
        #expect(bench.prompts == 1)
        #expect(await bench.count("send") == 1)
        #expect(await bench.count("control_check") == 0)
        #expect(await bench.host.control.ran.isEmpty)
        // The person's next tap sends the same message.
        bench.keyring.cancel(false)
        #expect(try await send(connection).id == "m1")
        #expect(await Set(bench.received("send")).count == 1)
        #expect(await bench.host.control.messages.count == 1)
    }

    @Test func aRefusedCheckFailsTheRequestAndSendsNothingAgain() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        await bench.host.fault("control_check", .answer(#"{"face_id_needed": {}}"#))
        await #expect(throws: refusedForFaceID) { try await send(connection) }
        #expect(await bench.count("send") == 1)
        #expect(bench.prompts == 1)
    }

    /// The phone's key is not the one in force, so a face would prove nothing.
    @Test func aKeyThatIsNotHereIsNotPromptedFor() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        await bench.host.setControl { $0.key = DeviceKey().publicKey }
        await #expect(throws: ControlError.keyNotHere) { try await send(connection) }
        #expect(bench.prompts == 0)
        #expect(await bench.count("send") == 1)
    }

    @Test func aStatusThatFailsPromptsForNothing() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        await bench.host.fault("control_status", .refuse("The store could not be read", code: nil))
        await #expect(throws: ConnectionError.commandFailed("The store could not be read")) { try await send(connection) }
        #expect(bench.prompts == 0)
    }

    /// The key in force signs: the old one while the new one waits, and the new once it is allowed.
    @Test func duringAReplacementTheKeyInForceSigns() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let old = bench.keyring.made[0]
        let setup = try await bench.access.setUp(scanned: await bench.host.openControlSetup(for: bench.device.id))
        _ = try await send(connection)
        #expect(bench.keyring.promptedKeys == [old])
        await bench.host.allowPendingControl()
        _ = try await send(connection, id: "m2")
        #expect(bench.keyring.promptedKeys == [old, setup.keyID])
    }

    // MARK: - One prompt for one connection

    @Test func changesRefusedTogetherShareOnePrompt() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        bench.keyring.whileAsking { [bench] in
            try? await eventually { await bench.count("send") >= 2 && bench.prompts == 1 }
            try? await Task.sleep(for: .milliseconds(20))
        }
        async let first = send(connection, id: "m1")
        async let second = send(connection, id: "m2")
        _ = try await (first, second)
        #expect(bench.prompts == 1)
        #expect(await bench.count("send") == 4)
        #expect(await bench.host.control.ran == ["send", "send"])
    }

    /// Refused before another tap's check, and told only after it.
    @Test func aChangeRefusedBeforeTheCheckIsNotPromptedForAfterIt() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let (gate, hold) = AsyncStream<Void>.makeStream()
        await bench.host.fault("a_change", .late(gate))
        async let held = connection.request(AnyChange(), from: ControlTap())
        try await eventually { await bench.count("a_change") == 1 }
        defer { hold.finish() }
        _ = try await send(connection)
        hold.finish()
        _ = try await held
        #expect(bench.prompts == 1)
        #expect(await bench.count("a_change") == 2)
        #expect(await bench.host.control.ran == ["send", "a_change"])
    }

    /// The mark is one connection's, so another's check covers nothing here.
    @Test func aCheckOfAnotherConnectionCoversNothing() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let other = bench.open()
        defer { other.close() }
        try await bench.afterReconnect(other)
        let (gate, hold) = AsyncStream<Void>.makeStream()
        await bench.host.fault("a_change", .late(gate))
        async let held = connection.request(AnyChange(), from: ControlTap())
        defer { hold.finish() }
        try await eventually { await bench.count("a_change") == 1 }
        _ = try await send(other)
        hold.finish()
        _ = try await held
        #expect(bench.prompts == 2)
        #expect(await bench.host.control.ran == ["send", "a_change"])
    }

    // MARK: - Only its own way

    @Test func noOtherWaySendsAFaceIDCommand() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        struct Disguised: HostCommand {
            typealias Reply = NoReply
            static let type = "control_nonce"
        }
        await #expect(throws: ConnectionError.controlNotOffered) { try await connection.request(Disguised()) }
        #expect(await bench.count("control_nonce") == 0)
    }

    @Test func aConnectionWithoutAccessIsAsBefore() async throws {
        await bench.host.pairDevice(bench.device)
        await bench.host.setCapabilities(["events", "control-check"])
        await bench.host.setControl { $0.required = true; $0.key = DeviceKey().publicKey }
        let paired = PairedHost(name: "S", publicKey: bench.host.publicKey, addresses: [HostAddress(host: "studio.local")], level: .control)
        let connection = RemoteHostConnection(
            host: paired, deviceKey: bench.device, store: InMemoryPairedHostStore([paired]), appVersion: "1.0",
            dialer: FakeDialer(["studio.local": .answer], host: bench.host))
        defer { connection.close() }
        await #expect(throws: refusedForFaceID) { try await send(connection) }
        #expect(refusedForFaceID.errorDescription == FakeControl.words && !refusedForFaceID.mayHaveArrived)
        #expect(await bench.host.control.hellos == [["terminal", "councils"]])
        #expect(await !bench.host.commands.contains { $0.hasPrefix("control_") })
    }

    @Test func theHelloListsTheCheckOnlyWithAccess() async throws {
        let connection = await bench.connect()
        defer { connection.close() }
        try await bench.afterReconnect(connection)
        #expect(await bench.host.control.hellos == [["terminal", "control-check", "councils"]])
    }
}

/// Who waits for a prompt, who has gone, and a host that does not answer.
@Suite(.timeLimit(.minutes(1)))
struct ControlProofTests: Sendable {
    private let bench = ControlBench()
    private let hasty = ControlBench(limit: .milliseconds(500))

    private func send(_ connection: RemoteHostConnection, id: String = "m1", tap: ControlTap = ControlTap()) async throws -> Message {
        try await connection.request(SendCommand(id: id, recipient: "c1", body: "Hi"), from: tap)
    }

    private func sending(_ connection: RemoteHostConnection, id: String) -> Task<Message, any Error> {
        Task { try await send(connection, id: id) }
    }

    // MARK: - A fresh tap beside a spent one

    /// The spent tap's proof is still asking the host when the fresh tap's change is refused.
    @Test func aFreshTapThatJoinedASpentOnesProofHasItsOwnPrompt() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let spent = ControlTap()
        #expect(spent.prompts())
        let (gate, hold) = AsyncStream<Void>.makeStream()
        await bench.host.fault("control_nonce", .late(gate))
        let first = Task { try await send(connection, id: "m1", tap: spent) }
        defer { hold.finish() }
        try await eventually { await bench.count("control_nonce") == 1 }
        let second = Task { try await send(connection, id: "m2") }
        try await eventually { await bench.count("send") == 2 }
        try await Task.sleep(for: .milliseconds(20))
        #expect(bench.prompts == 0)
        hold.finish()
        #expect(try await second.value.id == "m2")
        await #expect(throws: refusedForFaceID) { _ = try await first.value }
        #expect(bench.prompts == 1 && bench.keyring.mostPrompting == 1)
        #expect(await bench.host.control.ran == ["send"])
    }

    @Test func manyFreshTapsBesideASpentOneShareOnePrompt() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let spent = ControlTap()
        #expect(spent.prompts())
        let (gate, hold) = AsyncStream<Void>.makeStream()
        await bench.host.fault("control_nonce", .late(gate))
        let first = Task { try await send(connection, id: "m0", tap: spent) }
        defer { hold.finish() }
        try await eventually { await bench.count("control_nonce") == 1 }
        var others: [Task<Message, any Error>] = []
        for index in 1...5 { others.append(sending(connection, id: "m\(index)")) }
        try await eventually { await bench.count("send") == 6 }
        try await Task.sleep(for: .milliseconds(20))
        hold.finish()
        for other in others { _ = try await other.value }
        await #expect(throws: refusedForFaceID) { _ = try await first.value }
        #expect(bench.prompts == 1 && bench.keyring.mostPrompting == 1)
    }

    // MARK: - A caller that has gone

    @Test func aCallerThatWentDuringThePromptSendsNothingAfterTheFace() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let (gate, hold) = AsyncStream<Void>.makeStream()
        bench.keyring.whileAsking { await outlast(gate) }
        let task = Task { try await send(connection) }
        try await eventually { bench.prompts == 1 }
        task.cancel()
        hold.finish()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        // The prompt ends after its caller is let go.
        try await Task.sleep(for: .milliseconds(50))
        #expect(await bench.count("control_check") == 0)
        #expect(await bench.count("send") == 1)
    }

    /// Before the link is there, and so before anything was sent.
    @Test(arguments: ["change", "forget", "setUp", "recover"])
    func aCallerThatWentWhileTheLinkWasWaitedForSendsNothing(_ name: String) async throws {
        await bench.host.pairDevice(bench.device)
        await bench.host.setCapabilities(["events", "control-check"])
        let scanned = await bench.host.openControlSetup(for: bench.device.id)
        let paired = PairedHost(name: "S", publicKey: bench.host.publicKey, addresses: [HostAddress(host: "studio.local")], level: .control)
        let connection = RemoteHostConnection(
            host: paired, deviceKey: bench.device, store: InMemoryPairedHostStore([paired]), appVersion: "1.0",
            dialer: FakeDialer(["studio.local": .slow(.milliseconds(150))], host: bench.host), control: bench.access)
        defer { connection.close() }
        let task = Task { [bench] in
            switch name {
            case "change": _ = try await connection.request(TicketCommand(), from: ControlTap())
            case "forget": _ = try await bench.access.forget(from: ControlTap())
            case "setUp": _ = try await bench.access.setUp(scanned: scanned)
            default: _ = try await bench.access.recover(typed: "TMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-YR")
            }
        }
        try await Task.sleep(for: .milliseconds(20))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        try await bench.afterReconnect(connection)
        #expect(await bench.count("create_ticket") == 0)
        #expect(await bench.count("control_forget") == 0)
        #expect(await bench.count("control_enroll") == 0)
        #expect(await bench.count("control_recover") == 0)
        #expect(bench.keyring.made.isEmpty)
        #expect(bench.prompts == 0)
    }

    // MARK: - One prompt for the phone

    /// The connection drops while its prompt shows, and a change on the next one is refused.
    @Test func aPromptThatOutlivesItsConnectionHasNoOtherOverIt() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let (gate, hold) = AsyncStream<Void>.makeStream()
        defer { hold.finish() }
        bench.keyring.whileAsking { [bench] in
            bench.keyring.whileAsking(nil)
            await outlast(gate)
        }
        let first = Task { try await send(connection, id: "m1") }
        try await eventually { bench.prompts == 1 }
        try await bench.reconnect(connection)
        let second = Task { try await send(connection, id: "m2") }
        try await eventually { await bench.count("send") == 2 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(bench.prompts == 1)
        hold.finish()
        await #expect(throws: ConnectionError.notConnected) { _ = try await first.value }
        #expect(try await second.value.id == "m2")
        #expect(bench.prompts == 2)
        #expect(bench.keyring.mostPrompting == 1)
    }

    /// Two hosts, one phone: a setup's face waits for a change's, and goes away with its asker.
    @Test(arguments: [true, false])
    func anotherHostsPromptWaitsForThisOnes(_ isCancelled: Bool) async throws {
        let turn = PromptTurn()
        let other = ControlBench()
        let mine = ControlBench.access(bench.keyring, bench.records, bench.clock, .seconds(30), KeyChanges(), turn)
        let theirs = ControlBench.access(bench.keyring, other.records, other.clock, .seconds(30), KeyChanges(), turn)
        let key = try await bench.keyring.make(for: bench.hostID)
        await bench.host.pairDevice(bench.device)
        await bench.host.setCapabilities(["control-check"])
        await bench.host.setControl { $0.required = true; $0.key = key }
        await other.host.pairDevice(other.device)
        await other.host.setCapabilities(["control-check"])
        let connection = bench.open(access: mine)
        let second = other.open(access: theirs)
        defer { connection.close(); second.close() }
        let (gate, hold) = AsyncStream<Void>.makeStream()
        defer { hold.finish() }
        bench.keyring.whileAsking { await outlast(gate) }
        let change = Task { try await send(connection) }
        try await eventually { bench.prompts == 1 }
        let scanned = await other.host.openControlSetup(for: other.device.id)
        let setUp = Task { try await theirs.setUp(scanned: scanned) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(bench.keyring.made.count == 1)
        if isCancelled {
            setUp.cancel()
            // At once, though the prompt still shows.
            await #expect(throws: CancellationError.self) { _ = try await setUp.value }
        }
        hold.finish()
        _ = try await change.value
        if !isCancelled { _ = try await setUp.value }
        #expect(bench.keyring.made.count == (isCancelled ? 1 : 2))
        #expect(bench.keyring.mostPrompting == 1)
    }

    @Test func theAppsAccessesShareOneTurn() async throws {
        let access = ControlAccess(keyring: bench.keyring, records: bench.records)
        let key = try await bench.keyring.make(for: bench.hostID)
        await bench.host.setControl { $0.required = true; $0.key = key }
        let unused = await bench.connect()
        unused.close()
        let connection = bench.open(access: access)
        defer { connection.close() }
        let change = try await PromptTurn.shared.hold { [bench] in
            let change = sending(connection, id: "m1")
            try await eventually { await bench.count("send") == 1 }
            try await Task.sleep(for: .milliseconds(50))
            #expect(bench.prompts == 0)
            return change
        }
        _ = try await change.value
        #expect(bench.prompts == 1)
    }

    private static func hold(_ turn: PromptTurn, _ work: @escaping @Sendable () async -> Void) -> Task<Void, any Error> {
        Task { try await turn.hold(work) }
    }

    /// In order, one at a time, and a waiter that goes is passed over.
    @Test func theTurnGoesRoundInOrder() async throws {
        let turn = PromptTurn()
        let order = Locked<[Int]>([])
        let (gate, hold) = AsyncStream<Void>.makeStream()
        let first = Self.hold(turn) { await outlast(gate) }
        try await Task.sleep(for: .milliseconds(20))
        var waiting: [Task<Void, any Error>] = []
        for index in 0..<6 {
            waiting.append(Self.hold(turn) { order.change { $0.append(index) } })
            try await Task.sleep(for: .milliseconds(20))
        }
        waiting[2].cancel()
        await #expect(throws: CancellationError.self) { try await waiting[2].value }
        hold.finish()
        try await first.value
        for (index, waiter) in waiting.enumerated() where index != 2 { try await waiter.value }
        #expect(order.value == [0, 1, 3, 4, 5])
        // Free again, also after work that throws.
        await #expect(throws: TookTooLong.self) { try await turn.hold { throw TookTooLong() } }
        #expect(try await turn.hold { 7 } == 7)
    }

    /// One of two goes: the other's change is made, with the one face.
    @Test(arguments: [true, false])
    func aCallerThatStaysHasItsChange(_ firstGoes: Bool) async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let (gate, hold) = AsyncStream<Void>.makeStream()
        bench.keyring.whileAsking { await outlast(gate) }
        let first = Task { try await send(connection, id: "m1") }
        try await eventually { bench.prompts == 1 }
        let second = Task { try await send(connection, id: "m2") }
        try await eventually { await bench.count("send") == 2 }
        try await Task.sleep(for: .milliseconds(20))
        (firstGoes ? first : second).cancel()
        hold.finish()
        await #expect(throws: CancellationError.self) { _ = try await (firstGoes ? first : second).value }
        _ = try await (firstGoes ? second : first).value
        #expect(bench.prompts == 1)
        #expect(await bench.host.control.messages.keys.sorted() == [firstGoes ? "m2" : "m1"])
    }

    /// Everyone left, and the prompt still shows: a new tap waits it out, and then has its own.
    @Test func aTapAfterEveryoneLeftWaitsForThePromptAndHasItsOwn() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let (gate, hold) = AsyncStream<Void>.makeStream()
        bench.keyring.whileAsking { [bench] in
            bench.keyring.whileAsking(nil)
            await outlast(gate)
        }
        let gone = Task { try await send(connection, id: "m1") }
        try await eventually { bench.prompts == 1 }
        gone.cancel()
        let next = Task { try await send(connection, id: "m2") }
        try await eventually { await bench.count("send") == 2 }
        try await Task.sleep(for: .milliseconds(20))
        #expect(bench.prompts == 1)
        hold.finish()
        _ = try await next.value
        await #expect(throws: CancellationError.self) { _ = try await gone.value }
        #expect(bench.prompts == 2 && bench.keyring.mostPrompting == 1)
        #expect(await bench.host.control.ran == ["send"])
    }

    @Test func aCallerThatWentBeforeThePromptIsNotPrompted() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let (gate, hold) = AsyncStream<Void>.makeStream()
        await bench.host.fault("control_nonce", .late(gate))
        let tap = ControlTap()
        let task = Task { try await send(connection, tap: tap) }
        try await eventually { await bench.count("control_nonce") == 1 }
        task.cancel()
        hold.finish()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        try await Task.sleep(for: .milliseconds(50))
        #expect(bench.prompts == 0 && tap.prompts())
    }

    // MARK: - A host that does not answer

    @Test(arguments: ["control_status", "control_nonce", "control_check"])
    func anUnansweredCheckEndsAsTheRefusalAndTheConnectionStays(_ command: String) async throws {
        let connection = try await hasty.required()
        defer { connection.close() }
        await hasty.host.fault(command, .ignore)
        let error = await #expect(throws: ConnectionError.self) { _ = try await send(connection) }
        #expect(error == refusedForFaceID && error?.mayHaveArrived == false)
        #expect(await hasty.count("send") == 1)
        #expect(await hasty.host.control.hellos.count == 1)
        // Nor does it hold the next tap's change.
        #expect(try await send(connection, id: "m2").id == "m2")
        #expect(await hasty.host.control.hellos.count == 1)
    }

    @Test func anUnansweredForgettingIsUnconfirmed() async throws {
        let connection = try await hasty.checked()
        defer { connection.close() }
        await hasty.host.fault("control_forget", .ignore)
        #expect(try await hasty.access.forget(from: ControlTap()) == .unconfirmed)
        #expect(hasty.keyring.keys(for: hasty.hostID).count == 1)
        #expect(try await hasty.access.forget(from: ControlTap()) == .forgotten)
    }

    @Test func anUnansweredResumeEndsTheTryAndKeepsTheToken() async throws {
        let connection = try await hasty.checked()
        defer { connection.close() }
        await hasty.host.fault("control_resume", .ignore)
        try await hasty.reconnect(connection)
        #expect(await hasty.count("control_resume") == 2)
        #expect(hasty.access.holdsToken)
    }

    /// What the app has when it says nothing of it.
    @Test func anAnswerAfterTheLimitIsNoAnswer() async throws {
        let connection = try await hasty.required()
        defer { connection.close() }
        let (gate, hold) = AsyncStream<Void>.makeStream()
        await hasty.host.fault("control_check", .late(gate))
        await #expect(throws: refusedForFaceID) { _ = try await send(connection) }
        hold.finish()
        try await Task.sleep(for: .milliseconds(20))
        #expect(!hasty.access.holdsToken)
        #expect(await hasty.count("send") == 1)
    }

    // MARK: - The token's deadline

    @Test func theTokenGoesAtItsDeadlineWithTheConnectionOpen() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        #expect(bench.access.holdsToken)
        bench.clock.advance(.seconds(299))
        try await Task.sleep(for: .milliseconds(30))
        #expect(bench.access.holdsToken)
        bench.clock.advance(.seconds(1))
        try await eventually { !bench.access.holdsToken }
    }

    @Test func aShorterDeadlineFromAResumeIsKeptToo() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.setControl { $0.now += .seconds(290) }
        try await bench.reconnect(connection)
        bench.clock.advance(.seconds(10))
        try await eventually { !bench.access.holdsToken }
    }

    @Test func anOldDeadlineDoesNotTakeANewToken() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.setControl { $0.now += FakeControl.life }
        bench.clock.advance(.seconds(200))
        _ = try await send(connection)
        bench.clock.advance(.seconds(100))
        try await Task.sleep(for: .milliseconds(30))
        #expect(bench.access.holdsToken)
        bench.clock.advance(.seconds(200))
        try await eventually { !bench.access.holdsToken }
    }

    /// By the phone's own clock, as in the app: held once the check is answered, let go at its deadline.
    @Test func theRealClockTakesItToo() async throws {
        let access = ControlAccess(keyring: bench.keyring, records: bench.records)
        let key = try await bench.keyring.make(for: bench.hostID)
        await bench.host.setControl { $0.required = true; $0.key = key }
        let unused = await bench.connect()
        unused.close()
        let connection = bench.open(access: access)
        defer { connection.close() }
        let token = Data(count: 32).base64EncodedString()
        let life = Duration.seconds(3)
        await bench.host.fault("control_check", .answer(#"{"checked": {"resume_token": "\#(token)", "ends_in_ms": 3000}}"#))
        // The change sent again waits at the host, so the token is looked at as soon as the check is answered.
        let (gate, open) = AsyncStream<Void>.makeStream()
        await bench.host.fault("send", .refuse(FakeControl.words, code: faceIDNeeded), .late(gate))
        let checked = ContinuousClock.now
        let sending = Task { [connection] in _ = try? await send(connection) }
        try await eventually { await bench.count("send") == 2 }
        #expect(access.holdsToken)
        open.finish()
        await sending.value
        // Room on a slow machine: 10 seconds past the deadline.
        while access.holdsToken, ContinuousClock.now - checked < life + .seconds(10) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!access.holdsToken)
        // Let go at its deadline, not before: the check was sent after `checked`.
        #expect(ContinuousClock.now - checked >= life)
    }
}

/// A reply that was lost is no refusal: the change may have been made.
@Suite(.timeLimit(.minutes(1)))
struct ControlLostReplyTests: Sendable {
    private let bench = ControlBench()

    private func settle(_ connection: RemoteHostConnection) async throws {
        try await bench.afterReconnect(connection)
        // Long enough for anything that would be sent again.
        try await Task.sleep(for: .milliseconds(30))
    }

    /// Every change, checked already, whose reply is lost: nothing is sent again by itself.
    @Test(arguments: ["send", "send_to_assistant", "create_ticket", "resolve_attention", "dismiss_attention", "a_change"])
    func nothingIsSentAgain(_ type: String) async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        let changes: [String: any ChangeCommand] = [
            "send": SendCommand(id: "m1", recipient: "c1", body: "Hi"), "send_to_assistant": AssistantCommand(), "create_ticket": TicketCommand(),
            "resolve_attention": ResolveAttentionCommand(id: "a1", answer: "Yes"), "dismiss_attention": DismissAttentionCommand(id: "a1"),
            "a_change": AnyChange()
        ]
        let before = await bench.count(type)
        await bench.host.fault(type, .dropAfter)
        let error = await #expect(throws: ConnectionError.self) { try await perform(changes[type]!, on: connection) }
        #expect(error?.mayHaveArrived == true)
        try await settle(connection)
        #expect(await bench.count(type) == before + 1)
        #expect(bench.prompts == 1)
    }

    /// The same after a prompt: the one resend is the last.
    @Test(arguments: ["send_to_assistant", "create_ticket", "send"])
    func nothingIsSentAThirdTime(_ type: String) async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        await bench.host.fault(type, .refuse(FakeControl.words, code: faceIDNeeded), .dropAfter)
        let changes: [String: any ChangeCommand] = [
            "send_to_assistant": AssistantCommand(), "create_ticket": TicketCommand(), "send": SendCommand(id: "m1", recipient: "c1", body: "Hi")
        ]
        let error = await #expect(throws: ConnectionError.self) { try await perform(changes[type]!, on: connection) }
        #expect(error?.mayHaveArrived == true)
        try await settle(connection)
        #expect(await bench.count(type) == 2)
        #expect(await bench.host.control.ran == [type])
        #expect(bench.prompts == 1)
    }

    private func perform(_ change: some ChangeCommand, on connection: RemoteHostConnection) async throws {
        _ = try await connection.request(change, from: ControlTap())
    }

    /// The person's retry with the same id is stored once.
    @Test func theSameMessageAgainIsOneMessage() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        let command = SendCommand(id: "m1", recipient: "c1", body: "Hi")
        await bench.host.fault("send", .dropAfter)
        await #expect(throws: ConnectionError.self) { try await connection.request(command, from: ControlTap()) }
        try await settle(connection)
        #expect(try await connection.request(command, from: ControlTap()).id == "m1")
        #expect(await bench.host.control.messages == ["m1": "Hi"])
        #expect(await Set(bench.received("send")).count == 1)
        #expect(bench.prompts == 1)
    }

    /// A second answer is refused as already resolved, which is how the app shows it answered.
    @Test func anAnswerWhoseReplyWasLostShowsAsAnswered() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.fault("resolve_attention", .dropAfter)
        await #expect(throws: ConnectionError.self) {
            try await connection.request(ResolveAttentionCommand(id: "a1", answer: "Yes"), from: ControlTap())
        }
        try await settle(connection)
        #expect(await bench.host.control.answers == ["a1": "Yes"])
        let error = await #expect(throws: ConnectionError.self) {
            try await connection.request(ResolveAttentionCommand(id: "a1", answer: "No"), from: ControlTap())
        }
        #expect(error?.isAlreadyResolved == true)
        #expect(await bench.host.control.answers == ["a1": "Yes"])
    }

    /// Refused, and the connection drops during the prompt: nothing ran, so nothing may have arrived.
    @Test func aConnectionDroppedDuringThePromptSendsNothingAgain() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        bench.keyring.whileAsking { [bench] in
            await bench.host.dropConnections()
            try? await eventually { (try? await connection.request(SnapshotCommand())) != nil }
        }
        await #expect(throws: ConnectionError.notConnected) {
            try await connection.request(SendCommand(id: "m1", recipient: "c1", body: "Hi"), from: ControlTap())
        }
        #expect(!ConnectionError.notConnected.mayHaveArrived)
        try await settle(connection)
        #expect(await bench.count("send") == 1)
        #expect(bench.prompts == 1)
        #expect(await bench.host.control.ran.isEmpty)
    }

    @Test(arguments: ["control_status", "control_nonce", "control_check"])
    func aLostReplyOfTheCheckSendsNothingAgain(_ type: String) async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        await bench.host.fault(type, .dropAfter)
        await #expect(throws: ConnectionError.notConnected) {
            try await connection.request(SendCommand(id: "m1", recipient: "c1", body: "Hi"), from: ControlTap())
        }
        try await settle(connection)
        #expect(await bench.count("send") == 1)
        #expect(await bench.host.control.ran.isEmpty)
    }

    /// An answer no one can read says nothing of the change, which was refused before it.
    @Test(arguments: ["control_status", "control_nonce", "control_check"])
    func anUnreadableCheckIsTheRefusal(_ type: String) async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        await bench.host.fault(type, .garble)
        await #expect(throws: refusedForFaceID) {
            try await connection.request(SendCommand(id: "m1", recipient: "c1", body: "Hi"), from: ControlTap())
        }
        #expect(await bench.count("send") == 1)
    }

    // MARK: - Uploads

    private func upload(_ pieces: Int) -> Upload {
        Upload(id: "u1", name: "Photo 1.jpg", data: Data((0..<(pieces * Upload.pieceLimit)).map { UInt8(truncatingIfNeeded: $0 * 7) }))
    }

    @Test func anUploadWhoseCheckEndsBetweenPiecesPromptsOnceAndGoesOn() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        let upload = upload(4)
        let uploader = Uploader(connection: connection, tap: ControlTap(), sleep: { _ in })
        let sent = try await uploader.send(upload) { [bench] progress in
            if progress.stored == 2 * Upload.pieceLimit { await bench.host.setControl { $0.now += FakeControl.life } }
        }
        #expect(sent.isComplete)
        #expect(await bench.host.control.uploads["u1"] == upload.data)
        #expect(bench.prompts == 2)
        // Four pieces, and the third once more after its refusal.
        let offsets = await bench.received("upload_attachment")
        try #require(offsets.count == 5)
        #expect(Set(offsets).count == 4)
        #expect(offsets[2] == offsets[3])
    }

    @Test func anUploadPromptsForItsTapOnlyOnce() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let uploader = Uploader(connection: connection, tap: ControlTap(), sleep: { _ in })
        await #expect(throws: refusedForFaceID) {
            try await uploader.send(upload(3)) { [bench] _ in await bench.host.setControl { $0.now += FakeControl.life } }
        }
        #expect(bench.prompts == 1)
        #expect(await bench.host.control.uploads["u1"]?.count == Upload.pieceLimit)
    }

    @Test func aPieceWhoseReplyIsLostGoesAgainAndPromptsForNothing() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.fault("upload_attachment", .dropAfter)
        let upload = upload(2)
        let uploader = Uploader(connection: connection, tap: ControlTap(), sleep: { _ in try await Task.sleep(for: .milliseconds(5)) })
        #expect(try await uploader.send(upload).isComplete)
        #expect(await bench.host.control.uploads["u1"] == upload.data)
        #expect(bench.prompts == 1)
    }

    @Test func anUploadWithoutATapNeverPrompts() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        await #expect(throws: refusedForFaceID) { try await Uploader(connection: connection, sleep: { _ in }).send(upload(1)) }
        #expect(bench.prompts == 0)
    }
}

/// The resume token: before anything else on a new connection, and in memory only.
@Suite(.timeLimit(.minutes(1)))
struct ControlResumeTests: Sendable {
    private let bench = ControlBench()

    private func change(_ connection: RemoteHostConnection) async throws {
        _ = try await connection.request(AnyChange(), from: ControlTap())
    }

    private var commandsSinceTheCheck: [String] {
        get async {
            let commands = await bench.host.commands
            return Array(commands[(commands.lastIndex(of: "control_check")! + 2)...])
        }
    }

    @Test func aNewConnectionResumesBeforeAnythingElse() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        try await bench.reconnect(connection)
        #expect(await commandsSinceTheCheck.prefix(2) == ["control_resume", "subscribe"])
        try await change(connection)
        #expect(bench.prompts == 1)
        // Then the status, asked on every new connection.
        #expect(await bench.count("control_status") == 3)
    }

    @Test func withoutATokenNothingIsResumed() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        try await bench.reconnect(connection)
        #expect(await bench.count("control_resume") == 0)
    }

    @Test func aRefusedResumeIsSilentAndDropsTheToken() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.setControl { $0.mark = nil; $0.token = nil }
        let hellos = await bench.host.control.hellos.count
        try await bench.reconnect(connection)
        #expect(await bench.count("control_resume") == 1)
        // The connection stayed, and no one was asked.
        #expect(await bench.host.control.hellos.count == hellos + 1)
        #expect(bench.prompts == 1)
        try await bench.reconnect(connection)
        #expect(await bench.count("control_resume") == 1)
    }

    @Test(arguments: [FakeControl.Fault.refuse("The connection closed", code: nil), .garble, .answer("{}")])
    func aResumeThatGoesWrongCostsTheConnectionNothing(_ fault: FakeControl.Fault) async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        let hellos = await bench.host.control.hellos.count
        await bench.host.fault("control_resume", fault)
        try await bench.reconnect(connection)
        #expect(await bench.host.control.hellos.count == hellos + 1)
        #expect(bench.prompts == 1)
    }

    @Test func aResumeWhoseReplyIsLostIsTriedOnTheNextConnection() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.fault("control_resume", .dropAfter)
        try await bench.reconnect(connection)
        #expect(await bench.count("control_resume") == 2)
        try await change(connection)
        #expect(bench.prompts == 1)
    }

    /// However often it is resumed, it ends with the 5 minutes of the check.
    @Test func aResumeExtendsNothing() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        bench.clock.advance(.seconds(200))
        // A host that answers a whole check again moves nothing here.
        try await bench.reconnect(connection)
        #expect(await bench.count("control_resume") == 1)
        bench.clock.advance(.seconds(101))
        try await bench.reconnect(connection)
        #expect(await bench.count("control_resume") == 1)
        // And what was dropped stays dropped.
        bench.clock.advance(.seconds(-200))
        try await bench.reconnect(connection)
        #expect(await bench.count("control_resume") == 1)
    }

    @Test func aResumeMayShortenTheTokensLife() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.setControl { $0.now += .seconds(290) }
        try await bench.reconnect(connection)
        bench.clock.advance(.seconds(11))
        try await bench.reconnect(connection)
        #expect(await bench.count("control_resume") == 1)
    }

    @Test(arguments: ["9000000000000", "-5", "300000"])
    func noHostMakesACheckLonger(_ milliseconds: String) async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let token = Data(count: 32).base64EncodedString()
        await bench.host.fault("control_check", .answer(#"{"checked": {"resume_token": "\#(token)", "ends_in_ms": \#(milliseconds)}}"#))
        await bench.host.turnSwitch(true)
        _ = try? await connection.request(AnyChange(), from: ControlTap())
        bench.clock.advance(.seconds(300))
        try await bench.reconnect(connection)
        #expect(await bench.count("control_resume") == 0)
    }

    @Test func aNewCheckReplacesTheToken() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.setControl { $0.now += FakeControl.life }
        try await change(connection)
        try await bench.reconnect(connection)
        let tokens = await bench.host.control.tokens
        #expect(tokens.count == 2)
        let resumed = try #require(await bench.received("control_resume").first)
        #expect(resumed.replacingOccurrences(of: "\\/", with: "/").contains(tokens[1].base64EncodedString()))
    }

    /// Another host's connection is never sent the token, even made with the same access.
    @Test func theTokenGoesToNoOtherHost() async throws {
        let connection = try await bench.checked()
        connection.close()
        let other = FakeHost()
        await other.pairDevice(bench.device)
        await other.setCapabilities(["control-check"])
        let paired = PairedHost(name: "Other", publicKey: other.publicKey, addresses: [HostAddress(host: "other.local")], level: .control)
        let second = RemoteHostConnection(
            host: paired, deviceKey: bench.device, store: InMemoryPairedHostStore([paired]), appVersion: "1.0",
            dialer: FakeDialer(["other.local": .answer], host: other), control: bench.access)
        defer { second.close() }
        _ = try await second.request(SnapshotCommand())
        #expect(await !other.commands.contains("control_resume"))
    }

    /// Paired again: the same host and access, and another device key.
    @Test func theTokenGoesToNoOtherDevicesConnection() async throws {
        let connection = try await bench.checked()
        connection.close()
        let device = DeviceKey()
        await bench.host.pairDevice(device)
        let paired = PairedHost(name: "S", publicKey: bench.host.publicKey, addresses: [HostAddress(host: "studio.local")], level: .control)
        let second = RemoteHostConnection(
            host: paired, deviceKey: device, store: InMemoryPairedHostStore([paired]), appVersion: "1.0",
            dialer: FakeDialer(["studio.local": .answer], host: bench.host), control: bench.access)
        defer { second.close() }
        _ = try await second.request(SnapshotCommand())
        #expect(bench.access.holdsToken)
        #expect(await bench.count("control_resume") == 0)
    }

    /// A check on its way for 100 s: what it gives ends 300 s after it was sent.
    @Test func aChecksLifeCountsFromWhenItWasSent() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let (gate, hold) = AsyncStream<Void>.makeStream()
        defer { hold.finish() }
        await bench.host.fault("control_check", .late(gate))
        let change = Task { _ = try await connection.request(AnyChange(), from: ControlTap()) }
        try await eventually { await bench.count("control_check") == 1 }
        bench.clock.advance(.seconds(100))
        hold.finish()
        try await change.value
        bench.clock.advance(.seconds(199))
        try await Task.sleep(for: .milliseconds(30))
        #expect(bench.access.holdsToken)
        bench.clock.advance(.seconds(1))
        try await eventually { !bench.access.holdsToken }
    }

    /// 100 s were left when the resume was sent, and it was 50 s on its way.
    @Test func aResumesLifeCountsFromWhenItWasSent() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        let (gate, hold) = AsyncStream<Void>.makeStream()
        defer { hold.finish() }
        await bench.host.setControl { $0.now += .seconds(200) }
        await bench.host.fault("control_resume", .late(gate))
        await bench.host.dropConnections()
        try await eventually { await bench.count("control_resume") == 1 }
        bench.clock.advance(.seconds(50))
        hold.finish()
        try await bench.afterReconnect(connection)
        bench.clock.advance(.seconds(49))
        try await Task.sleep(for: .milliseconds(30))
        #expect(bench.access.holdsToken)
        bench.clock.advance(.seconds(1))
        try await eventually { !bench.access.holdsToken }
    }

    /// The Mac updated back to one without the check.
    @Test func aHostThatStoppedOfferingTheCheckIsSentNoToken() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.setCapabilities(["events"])
        try await bench.reconnect(connection)
        #expect(await bench.count("control_resume") == 0)
    }

    // MARK: - In memory only

    /// No description of anything that holds a secret shows it.
    @Test func noDescriptionShowsASecret() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        let token = try #require(await bench.host.control.token)
        let nonce = try #require(await bench.host.control.sentNonces.last)
        let secret = Data((0..<32).map { UInt8($0 + 65) })
        let bytes = TerminalBytes(secret)
        let code = try ControlRecoveryCode(typed: "TMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-YR")
        let setup = try ControlSetupCode(scanned: await bench.host.openControlSetup(for: bench.device.id))
        let setupSecret = try #require(await bench.host.control.setupSecret)
        // Not the connection: its dialer leads to the fake host, which keeps all it was sent.
        let values: [Any] = [
            bench.access, ControlResumeCommand(resumeToken: bytes), ControlCheckCommand(nonce: bytes, signature: bytes),
            ControlRecoverCommand(code: code.bytes, publicKey: bytes), ControlChecked.checked(token: bytes, endsIn: .zero), code, setup
        ]
        var described = ""
        for value in values {
            described += String(describing: value) + String(reflecting: value)
            dump(value, to: &described)
        }
        for hidden in [token, nonce, secret, code.bytes.data, setupSecret] {
            for form in [hidden.base64EncodedString(), hidden.hex, "\(Array(hidden))", String(decoding: hidden, as: UTF8.self)] {
                #expect(!described.contains(form))
                #expect(!described.contains(form.replacingOccurrences(of: "/", with: "\\/")))
            }
        }
    }

    /// A secret as it is written plainly, and as JSON writes it, which escapes a slash.
    private func forms(of secret: Data) -> [String] {
        let plain = secret.base64EncodedString()
        return [plain, plain.replacingOccurrences(of: "/", with: "\\/"), secret.hex]
    }

    /// Whatever goes wrong with a command that carries a secret, or a reply that does, no words of it
    /// say the secret.
    @Test(arguments: [
        FakeControl.Fault.refuse("No", code: nil), .garble, .answer("{}"), .ignore, .dropAfter,
        .answer(#"{"checked": {"resume_token": "QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVpbXF1eX2A/", "ends_in_ms": "soon"}}"#)
    ])
    func noErrorSaysASecret(_ fault: FakeControl.Fault) async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        // One whose base64 has slashes, and the one in the last reply.
        let secret = Data((0..<32).map { $0 % 2 == 0 ? 255 : 254 })
        let answered = try #require(Data(base64Encoded: "QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVpbXF1eX2A/"))
        #expect(secret.base64EncodedString().contains("/"))
        let bytes = TerminalBytes(secret)
        let commands: [any ControlCommand] = [
            ControlResumeCommand(resumeToken: bytes), ControlCheckCommand(nonce: bytes, signature: bytes),
            ControlRecoverCommand(code: bytes, publicKey: bytes), ControlEnrollCommand(publicKey: bytes, proof: bytes)
        ]
        for command in commands {
            await bench.host.fault(type(of: command).type, fault)
            let error = await failure(of: command, on: connection)
            let words = String(reflecting: error) + String(describing: error) + (error?.errorDescription ?? "")
            for form in forms(of: secret) + forms(of: answered) { #expect(!words.contains(form)) }
            #expect(error != nil)
            try await bench.afterReconnect(connection)
        }
    }

    private func failure(of command: some ControlCommand, on connection: RemoteHostConnection) async -> ConnectionError? {
        do {
            _ = try await connection.controlLink().controlRequest(command, within: .milliseconds(300))
            return nil
        } catch {
            return error as? ConnectionError
        }
    }

    @Test func noRecordHoldsTheToken() async throws {
        for _ in 0..<20 {
            let bench = ControlBench()
            let connection = try await bench.checked()
            defer { connection.close() }
            let token = try #require(await bench.host.control.token)
            bench.clock.advance(.seconds(1))
            _ = try await bench.access.status()
            let record = try #require(bench.records.kept(of: bench.hostID))
            let written = String(decoding: try JSONEncoder().encode(record), as: UTF8.self) + String(reflecting: record)
            for form in forms(of: token) { #expect(!written.contains(form)) }
        }
    }

    /// What Face ID's code may not name, so that no secret reaches a file, a default or a log.
    @Test func noneOfItsCodeWritesOrLogsAnything() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/WiffletreeKit/Control")
        let files = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
        #expect(files.count >= 5)
        let banned = [
            "FileManager", "FileHandle", "UserDefaults", "URL(", ".write(", "fopen", "NSLog", "Logger", "os_log", "OSLog", "import OSLog", "import os",
            "print(", "dump(", "SecItem", "NSUbiquitous", "UIPasteboard", "NotificationCenter", "withUnsafeBytes"
        ]
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for name in banned { #expect(!text.contains(name), "\(file.lastPathComponent): \(name)") }
        }
    }

    @Test(arguments: [0, 16, 31, 33, 64])
    func aTokenOrNonceOfAnotherLengthIsNotTaken(_ count: Int) {
        let text = Data(count: count).base64EncodedString()
        let checked = #"{"checked": {"resume_token": "\#(text)", "ends_in_ms": 1}}"#
        #expect(throws: (any Error).self) { try HostJSON.decoder.decode(ControlChecked.self, from: Data(checked.utf8)) }
        #expect(throws: (any Error).self) {
            try HostJSON.decoder.decode(ControlNonceCommand.Reply.self, from: Data(#"{"nonce": "\#(text)"}"#.utf8))
        }
    }

    @Test func aReplyThatSaysBothIsNotAChecked() throws {
        let text = Data(count: 32).base64EncodedString()
        let both = #"{"checked": {"resume_token": "\#(text)", "ends_in_ms": 1}, "face_id_needed": {}}"#
        guard case .faceIDNeeded = try HostJSON.decoder.decode(ControlChecked.self, from: Data(both.utf8)) else {
            Issue.record("taken as checked")
            return
        }
    }
}
