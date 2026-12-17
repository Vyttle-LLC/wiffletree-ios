import Foundation
import Synchronization
import Testing
@testable import WiffletreeKit

private let typedCode = "TMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-YR"
private let codeBytes = Data(hex: "d5356a8aa97cb7e02e8feb676a393ef6")!

/// A host never has a key this phone lost: one change of them at a time, and what a deletion may take.
@Suite(.timeLimit(.minutes(1)))
struct ControlKeyTests: Sendable {
    private let bench = ControlBench()

    private var keys: [KeyID] { bench.keyring.keys(for: bench.hostID) }

    private func code() async -> String { await bench.host.openControlSetup(for: bench.device.id) }

    private func connect() async throws -> RemoteHostConnection {
        let connection = try await bench.required()
        await bench.host.setControl { $0.code = codeBytes }
        return connection
    }

    /// The host's key, and whether this phone has it.
    private var hasTheHostsKey: Bool {
        get async { await bench.host.control.key.map { keys.contains(KeyID(publicKey: $0)) } ?? true }
    }

    // MARK: - One at a time

    /// 1a: the reply to forgetting is slow, and a setup would begin meanwhile.
    @Test func aSetupDuringASlowForgettingIsRefused() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        let (gate, hold) = AsyncStream<Void>.makeStream()
        await bench.host.fault("control_forget", .late(gate))
        async let forgetting = bench.access.forget(from: ControlTap())
        defer { hold.finish() }
        try await eventually { await bench.count("control_forget") == 1 }
        let scanned = await code()
        await #expect(throws: ControlError.keyChangeRunning) { _ = try await bench.access.setUp(scanned: scanned) }
        hold.finish()
        #expect(try await forgetting == .forgotten)
        // Then it goes ahead, and its key stays.
        let setup = try await bench.access.setUp(scanned: scanned)
        await bench.host.allowPendingControl()
        #expect(keys == [setup.keyID])
        #expect(await hasTheHostsKey)
    }

    /// 1b: a recovery while a setup tries its key against the face.
    @Test func aRecoveryDuringASetupIsRefused() async throws {
        let connection = try await connect()
        defer { connection.close() }
        let refused = Locked(0)
        bench.keyring.whileMaking { [bench, refused] in
            bench.keyring.whileMaking(nil)
            do { _ = try await bench.access.recover(typed: typedCode) } catch ControlError.keyChangeRunning { refused.change { $0 += 1 } } catch {}
        }
        let setup = try await bench.access.setUp(scanned: await code())
        #expect(refused.value == 1)
        #expect(await bench.count("control_recover") == 0)
        await bench.host.allowPendingControl()
        _ = try await bench.access.status()
        #expect(keys == [setup.keyID])
        #expect(await hasTheHostsKey)
    }

    /// Whichever runs, none of the three may begin, and a status may.
    @Test(arguments: ["setUp", "recover", "forget"], ["setUp", "recover", "forget"])
    func noSecondChangeBeginsWhileOneRuns(_ first: String, _ second: String) async throws {
        let connection = try await connect()
        defer { connection.close() }
        let scanned = await code()
        let (gate, hold) = AsyncStream<Void>.makeStream()
        let command = ["setUp": "control_enroll", "recover": "control_recover", "forget": "control_forget"][first]!
        await bench.host.fault(command, .late(gate))
        async let running: Void = change(first, scanned)
        defer { hold.finish() }
        try await eventually { await bench.count(command) == 1 }
        let made = bench.keyring.made
        await #expect(throws: ControlError.keyChangeRunning) { try await change(second, scanned) }
        #expect(bench.keyring.made == made)
        _ = try await bench.access.status()
        hold.finish()
        _ = try? await running
        await #expect(throws: Never.self) { try await change("setUp", await code()) }
    }

    private func change(_ name: String, _ scanned: String) async throws {
        switch name {
        case "setUp": _ = try await bench.access.setUp(scanned: scanned)
        case "recover": _ = try await bench.access.recover(typed: typedCode)
        default: _ = try await bench.access.forget(from: ControlTap())
        }
    }

    /// Two accesses to one host share its keys, so they share the turn. Another host has its own.
    @Test func theTurnIsTheHostsAndNotTheAccesses() async throws {
        let changes = KeyChanges()
        let host = DeviceKey().id
        try changes.begin(for: host, keys: [])
        #expect(throws: ControlError.keyChangeRunning) { try changes.begin(for: host, keys: []) }
        #expect(throws: Never.self) { try changes.begin(for: DeviceKey().id, keys: []) }
        changes.end(for: host)
        #expect(throws: Never.self) { try changes.begin(for: host, keys: []) }
        // The app's accesses all have the one.
        let first = ControlAccess(keyring: bench.keyring, records: bench.records)
        let connection = await bench.connect()
        connection.close()
        let opened = bench.open(access: first)
        defer { opened.close() }
        try KeyChanges.shared.begin(for: bench.hostID, keys: [])
        defer { KeyChanges.shared.end(for: bench.hostID) }
        await #expect(throws: ControlError.keyChangeRunning) { _ = try await first.recover(typed: typedCode) }
    }

    @Test func aChangeThatFailsLeavesTheTurnFree() async throws {
        let connection = try await connect()
        defer { connection.close() }
        await bench.host.fault("control_enroll", .refuse("No", code: nil))
        await #expect(throws: ConnectionError.self) { _ = try await bench.access.setUp(scanned: await code()) }
        bench.keyring.cancel(true)
        await #expect(throws: SoftwareKeyring.Cancelled.self) { _ = try await bench.access.forget(from: ControlTap()) }
        bench.keyring.cancel(false)
        await #expect(throws: Never.self) { _ = try await bench.access.setUp(scanned: await code()) }
    }

    /// Waiting for another tap's prompt, or for its turn to prompt, it holds the host's turn. Cancelled,
    /// it lets go at once, though that prompt still shows.
    @Test(arguments: ["forget", "setUp", "recover"])
    func aChangeThatWaitsForAPromptLetsGoOfItsTurnAtOnce(_ name: String) async throws {
        let unused = try await connect()
        unused.close()
        let changes = KeyChanges()
        let access = ControlBench.access(bench.keyring, bench.records, bench.clock, .seconds(30), changes)
        let connection = bench.open(access: access)
        defer { connection.close() }
        let (gate, hold) = AsyncStream<Void>.makeStream()
        defer { hold.finish() }
        bench.keyring.whileAsking { await outlast(gate) }
        let other = Task { _ = try await connection.request(AnyChange(), from: ControlTap()) }
        try await eventually { bench.prompts == 1 }
        let scanned = await code()
        let waiting = Task { try await Self.change(name, scanned, access) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(throws: ControlError.keyChangeRunning) { try changes.begin(for: bench.hostID, keys: []) }
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
        #expect(throws: Never.self) { try changes.begin(for: bench.hostID, keys: []) }
        #expect(bench.keyring.made.count == 1)
        hold.finish()
        try await other.value
        #expect(await bench.count("control_forget") == (name == "forget" ? 1 : 0))
    }

    /// A keyring that does not answer for one host holds neither its turn nor another host's.
    @Test func aKeyringThatDoesNotAnswerHoldsNoTurn() async throws {
        let changes = KeyChanges()
        let blocked = BlockedKeyring()
        let unused = await bench.connect()
        unused.close()
        let access = ControlBench.access(blocked, bench.records, bench.clock, .seconds(30), changes)
        let connection = bench.open(access: access)
        defer { connection.close() }
        try await eventually { (try? await access.status()) != nil }
        blocked.block()
        let stuck = Task { _ = try? await access.recover(typed: typedCode) }
        // A status reads the keys too, as the connection's own may do at any time: both wait.
        let asking = Task { _ = try? await access.status() }
        try await eventually { blocked.waiting >= 2 }
        #expect(throws: Never.self) { try changes.begin(for: bench.hostID, keys: []) }
        #expect(throws: Never.self) { try changes.begin(for: DeviceKey().id, keys: []) }
        #expect(changes.deletable([], of: DeviceKey().id).isEmpty)
        blocked.letGo()
        await stuck.value
        await asking.value
    }

    // MARK: - What a forgetting leaves

    /// One the host may yet take stays, so it is not said that none is here.
    @Test func aForgettingThatLeavesAKeyHereSaysSo() async throws {
        let unused = try await connect()
        unused.close()
        let short = ControlBench.access(bench.keyring, bench.records, bench.clock, .milliseconds(500), KeyChanges())
        let connection = bench.open(access: short)
        defer { connection.close() }
        await bench.host.fault("control_enroll", .ignore)
        await #expect(throws: ConnectionError.timedOut) { _ = try await short.setUp(scanned: await code()) }
        #expect(try await short.forget(from: ControlTap()) == .forgottenOnHost)
        #expect(keys == [bench.keyring.made[1]])
    }

    /// The host did it, and was not heard: the first status that names none deletes what it would have.
    @Test(arguments: [FakeControl.Fault.garble, .runThenRefuse, .dropAfter])
    func anUnconfirmedForgettingIsFinishedByTheNextStatus(_ fault: FakeControl.Fault) async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.fault("control_forget", fault)
        if case .runThenRefuse = fault {
            // Refused, so the person was told that it is not done, and nothing is deleted.
            await #expect(throws: ConnectionError.self) { _ = try await bench.access.forget(from: ControlTap()) }
            _ = try await bench.access.status()
            #expect(keys.count == 1)
            return
        }
        #expect(try await bench.access.forget(from: ControlTap()) == .unconfirmed)
        try await bench.afterReconnect(connection)
        _ = try await bench.access.status()
        try await eventually { keys.isEmpty }
    }

    @Test func anUnconfirmedForgettingWhoseStatusFailedIsFinishedByTheNext() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.fault("control_status", .refuse("The store could not be read", code: nil))
        #expect(try await bench.access.forget(from: ControlTap()) == .unconfirmed)
        #expect(keys.count == 1)
        _ = try await bench.access.status()
        #expect(keys.isEmpty)
    }

    /// The host never had it: each status names the key, which stays, and works.
    @Test func anUnconfirmedForgettingThatWasNotDoneDeletesNothing() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.fault("control_forget", .dropBefore)
        #expect(try await bench.access.forget(from: ControlTap()) == .unconfirmed)
        // The check has ended, so no resume vouches for the key and the forgetting stays armed.
        await bench.host.setControl { $0.now += FakeControl.life }
        try await bench.afterReconnect(connection)
        for _ in 0..<3 { _ = try await bench.access.status() }
        #expect(keys.count == 1)
        // With any other key in force, too, none of ours is, and it goes.
        await bench.host.setControl { $0.key = DeviceKey().publicKey }
        _ = try await bench.access.status()
        #expect(keys.isEmpty)
    }

    /// While one waits nothing goes, and a key made after the forgetting is not its.
    @Test func anUnconfirmedForgettingTakesNoKeyMadeSince() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.fault("control_forget", .garble)
        #expect(try await bench.access.forget(from: ControlTap()) == .unconfirmed)
        let setup = try await bench.access.setUp(scanned: await code())
        _ = try await bench.access.status()
        #expect(keys == [bench.keyring.made[0], setup.keyID])
        // The human declines.
        await bench.host.setControl { $0.pendingKey = nil }
        _ = try await bench.access.status()
        #expect(keys == [setup.keyID])
    }

    /// Without a forgetting a host that names none deletes nothing: the key may be denied for a while.
    @Test func aStatusThatNamesNoneDeletesNothingByItself() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.setControl { $0.key = nil }
        for _ in 0..<3 { _ = try await bench.access.status() }
        #expect(keys.count == 1)
    }

    // MARK: - A recovery that worked unheard

    /// Recovered with the first try, whose reply and status were lost.
    private func recoverUnheard() async throws -> KeyID {
        await bench.host.fault("control_recover", .garble)
        await bench.host.fault("control_status", .refuse("The store could not be read", code: nil))
        let key = bench.keyring.made.count
        #expect(try await bench.access.recover(typed: typedCode) == .unconfirmed(bench.keyring.made[key]))
        return bench.keyring.made[key]
    }

    @Test(arguments: [false, true])
    func aRecoveryTriedAgainAfterOneThatWorkedIsToldAsRecovered(_ statusCameMeanwhile: Bool) async throws {
        let connection = try await connect()
        defer { connection.close() }
        let first = try await recoverUnheard()
        if statusCameMeanwhile { _ = try await bench.access.status() }
        #expect(try await bench.access.recover(typed: typedCode) == .recovered(first))
        #expect(keys == [first])
        // Told once: what is typed after that is a code that doesn't work.
        #expect(try await bench.access.recover(typed: typedCode) == .refused("That recovery code doesn't work"))
        #expect(keys == [first])
    }

    /// Another code was made since, so one that is refused now is not the one that was spent.
    @Test func aCodeMadeSinceIsNotToldAsTheSpentOne() async throws {
        let connection = try await connect()
        defer { connection.close() }
        let first = try await recoverUnheard()
        await bench.host.setControl { $0.code = Data(count: 16) }
        #expect(try await bench.access.recover(typed: typedCode) == .refused("That recovery code doesn't work"))
        #expect(keys == [first])
    }

    /// The first try did not work: the second is refused as it is.
    @Test func aRecoveryTriedAgainAfterOneThatDidNotWorkIsRefused() async throws {
        let connection = try await connect()
        defer { connection.close() }
        await bench.host.fault("control_recover", .answer("7"))
        _ = try await bench.access.recover(typed: typedCode)
        await bench.host.setControl { $0.code = nil }
        #expect(try await bench.access.recover(typed: typedCode) == .refused("That recovery code doesn't work"))
        #expect(await hasTheHostsKey)
    }

    /// Refused though it ran, with no status to say so: the next try's says it.
    @Test func aRecoveryRefusedThoughItRanIsToldByTheNext() async throws {
        let connection = try await connect()
        defer { connection.close() }
        await bench.host.fault("control_recover", .runThenRefuse)
        await bench.host.fault("control_status", .refuse("The store could not be read", code: nil))
        #expect(try await bench.access.recover(typed: typedCode) == .refused("Something went wrong"))
        #expect(try await bench.access.recover(typed: typedCode) == .recovered(bench.keyring.made[1]))
    }

    // MARK: - What a deletion may take

    /// A status that names a newer key, while a setup tries its own against the face.
    @Test func aStatusDuringASetupTakesNoKeyTheSetupMade() async throws {
        let connection = try await connect()
        defer { connection.close() }
        bench.keyring.whileMaking { [bench] in
            bench.keyring.whileMaking(nil)
            // Made after it, so that the setup's key is an older one, and in force.
            let newer = try! await bench.keyring.make(for: bench.hostID)
            await bench.host.setControl { $0.key = newer }
            _ = try? await bench.access.status()
        }
        let setup = try await bench.access.setUp(scanned: await code())
        #expect(keys.contains(setup.keyID))
    }

    /// Asked before the setup, and answered after it.
    @Test func aStatusTakesOnlyKeysThatWereThereWhenItWasAsked() async throws {
        let connection = try await connect()
        defer { connection.close() }
        let newer = try await bench.keyring.make(for: bench.hostID)
        let (gate, hold) = AsyncStream<Void>.makeStream()
        await bench.host.setControl { $0.key = newer }
        await bench.host.fault("control_status", .late(gate))
        async let status = bench.access.status()
        defer { hold.finish() }
        try await eventually { await bench.count("control_status") == 2 }
        // Put before the one in force, as a keyring that does not keep its order might.
        let late = try await bench.keyring.makeOldest(for: bench.hostID)
        hold.finish()
        _ = try await status
        #expect(keys.contains(late) && keys.contains(KeyID(publicKey: newer)))
        #expect(keys.count == 2)
    }

    /// A lost enrolment may come late, when a newer key is in force.
    @Test func aKeyWhoseEnrolmentWasLostOutlivesARecovery() async throws {
        let connection = try await connect()
        defer { connection.close() }
        let (gate, hold) = AsyncStream<Void>.makeStream()
        await bench.host.fault("control_enroll", .lost(gate))
        let short = ControlBench.access(bench.keyring, bench.records, bench.clock, .milliseconds(500), KeyChanges())
        let other = bench.open(access: short)
        defer { other.close() }
        await #expect(throws: ConnectionError.timedOut) { _ = try await short.setUp(scanned: await code()) }
        let lost = try #require(bench.keyring.made.last)
        guard case .recovered = try await short.recover(typed: typedCode) else {
            Issue.record("not recovered")
            return
        }
        hold.finish()
        try await eventually { await bench.host.control.pendingKey != nil }
        await bench.host.allowPendingControl()
        #expect(await bench.host.control.key.map(KeyID.init(publicKey:)) == lost)
        #expect(await hasTheHostsKey)
    }

    /// And a lost recovery, when a setup's key is in force.
    @Test func aKeyWhoseRecoveryWasLostOutlivesASetup() async throws {
        let connection = try await connect()
        defer { connection.close() }
        let (gate, hold) = AsyncStream<Void>.makeStream()
        await bench.host.fault("control_recover", .lost(gate))
        let short = ControlBench.access(bench.keyring, bench.records, bench.clock, .milliseconds(500), KeyChanges())
        let other = bench.open(access: short)
        defer { other.close() }
        let lost = try await short.recover(typed: typedCode)
        #expect(lost == .unconfirmed(bench.keyring.made[1]))
        _ = try await short.setUp(scanned: await code())
        await bench.host.allowPendingControl()
        _ = try await short.status()
        await bench.host.setControl { $0.code = codeBytes }
        hold.finish()
        try await eventually { await bench.host.control.key.map(KeyID.init(publicKey:)) == bench.keyring.made[1] }
        #expect(await hasTheHostsKey)
    }

    /// Once the host was heard to have it, it is a key like any other, and goes when it is replaced.
    @Test func aKeyThatWasHeardOfGoesWhenItIsReplaced() async throws {
        let connection = try await connect()
        defer { connection.close() }
        for _ in 0..<3 {
            _ = try await bench.access.setUp(scanned: await code())
            await bench.host.allowPendingControl()
            _ = try await bench.access.status()
        }
        #expect(keys == [bench.keyring.made[3]])
    }

    @Test func aRecoveredKeyGoesWhenItIsReplaced() async throws {
        let connection = try await connect()
        defer { connection.close() }
        _ = try await bench.access.recover(typed: typedCode)
        await bench.host.setControl { $0.code = codeBytes }
        let second = try await bench.access.recover(typed: typedCode)
        #expect(second == .recovered(keys[0]) && keys.count == 1)
    }

    /// A host that refuses what it did, and has the key all the same.
    @Test(arguments: ["setUp", "recover"])
    func aRefusalTheStatusContradictsDropsNoKey(_ name: String) async throws {
        let connection = try await connect()
        defer { connection.close() }
        await bench.host.fault(name == "setUp" ? "control_enroll" : "control_recover", .runThenRefuse)
        try? await change(name, await code())
        await bench.host.allowPendingControlIfAny()
        #expect(await hasTheHostsKey)
    }

    // MARK: - The app ended

    enum Step: String, CaseIterable, Sendable { case making, beforeItRan, afterItRan, asking }

    /// The next run does not know that an enrolment was lost, and takes no key newer than the one in force.
    @Test func aLostEnrolmentOutlivesTheAppWhileAnOlderKeyIsInForce() async throws {
        let connection = try await connect()
        connection.close()
        let (gate, hold) = AsyncStream<Void>.makeStream()
        defer { hold.finish() }
        await bench.host.setControl { $0.runsWhatAClosedConnectionHeld = true }
        await bench.host.fault("control_enroll", .lost(gate))
        let first = ControlBench.access(bench.keyring, bench.records, bench.clock, .milliseconds(500), KeyChanges())
        let opened = bench.open(access: first)
        await #expect(throws: ConnectionError.timedOut) { _ = try await first.setUp(scanned: await code()) }
        opened.close()
        let second = ControlBench.access(bench.keyring, bench.records, bench.clock, .seconds(5), KeyChanges())
        let again = bench.open(access: second)
        defer { again.close() }
        _ = try await second.status()
        hold.finish()
        try await eventually { await bench.host.control.pendingKey != nil }
        await bench.host.allowPendingControl()
        #expect(await hasTheHostsKey)
    }

    /// Ended at each step of each change. The next run sets up or recovers, and then the human allows
    /// whatever waits: the host's key is here.
    @Test(arguments: ["setUp", "recover", "forget"], Step.allCases)
    func theAppEndedAtEachStepLosesNoKey(_ name: String, _ step: Step) async throws {
        for next in ["setUp", "recover", "forget", "status"] {
            let bench = ControlBench()
            let key = try await bench.keyring.make(for: bench.hostID)
            await bench.host.pairDevice(bench.device)
            await bench.host.setCapabilities(["control-check"])
            await bench.host.setControl { $0.key = key; $0.code = codeBytes }
            let first = RunKeyring(bench.keyring)
            let access = ControlBench.access(first, bench.records, bench.clock, .milliseconds(40), KeyChanges())
            let connection = bench.open(access: access)
            try await eventually { await bench.count("control_status") == 1 }
            let end: @Sendable () -> Void = { first.end(); connection.close() }
            let command = ["setUp": "control_enroll", "recover": "control_recover", "forget": "control_forget"][name]!
            switch step {
            case .making: bench.keyring.whileMaking(end)
            case .beforeItRan: await bench.host.fault(command, .dropBefore)
            case .afterItRan: await bench.host.fault(command, .dropAfter)
            case .asking: await bench.host.fault("control_status", .dropAfter)
            }
            let scanned = await bench.host.openControlSetup(for: bench.device.id)
            _ = try? await Self.change(name, scanned, access)
            end()
            bench.keyring.whileMaking(nil)

            let second = ControlBench.access(bench.keyring, bench.records, bench.clock, .milliseconds(500), KeyChanges())
            let again = bench.open(access: second)
            try await eventually { (try? await second.status()) != nil }
            _ = try? await Self.change(next, await bench.host.reopenControlSetup(for: bench.device.id), second)
            await bench.host.allowPendingControlIfAny()
            _ = try? await second.status()
            let inForce = await bench.host.control.key.map(KeyID.init(publicKey:))
            #expect(inForce.map(bench.keyring.keys(for: bench.hostID).contains) ?? true, "\(name), \(step), then \(next)")
            again.close()
        }
    }

    private static func change(_ name: String, _ scanned: String, _ access: ControlAccess) async throws {
        switch name {
        case "setUp": _ = try await access.setUp(scanned: scanned)
        case "recover": _ = try await access.recover(typed: typedCode)
        case "forget": _ = try await access.forget(from: ControlTap())
        default: _ = try await access.status()
        }
    }

    // MARK: - Refused recoveries and setups

    @Test func refusedRecoveriesWithNoKeyInForceKeepNoKey() async throws {
        let connection = await bench.connect()
        defer { connection.close() }
        for _ in 0..<3 { #expect(try await bench.access.recover(typed: typedCode) == .refused("That recovery code doesn't work")) }
        #expect(bench.keyring.made.count == 3 && keys.isEmpty)
    }

    @Test func aRefusedSetupWithNoKeyInForceKeepsNoKey() async throws {
        let connection = await bench.connect()
        defer { connection.close() }
        await bench.host.fault("control_enroll", .refuse("No", code: nil))
        await #expect(throws: ConnectionError.commandFailed("No")) { _ = try await bench.access.setUp(scanned: await code()) }
        #expect(bench.keyring.made.count == 1 && keys.isEmpty)
    }

    @Test(arguments: ["setUp", "recover"])
    func refusedAndAStatusThatFailsKeepsTheKey(_ name: String) async throws {
        let connection = await bench.connect()
        defer { connection.close() }
        try await eventually { await bench.count("control_status") == 1 }
        await bench.host.fault("control_enroll", .refuse("No", code: nil))
        await bench.host.fault("control_status", .refuse("The store could not be read", code: nil))
        try? await change(name, await code())
        #expect(keys.count == 1)
    }

    /// The sheet went while the key was tried: it is not sent, and not kept.
    @Test(arguments: ["setUp", "recover"])
    func aChangeWhoseAskerHasGoneSendsNothing(_ name: String) async throws {
        let connection = try await connect()
        defer { connection.close() }
        let scanned = await code()
        let (gate, hold) = AsyncStream<Void>.makeStream()
        bench.keyring.whileMaking { await outlast(gate) }
        let task = Task { try await change(name, scanned) }
        try await eventually { bench.keyring.made.count == 2 }
        task.cancel()
        hold.finish()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await bench.count("control_enroll") == 0)
        #expect(await bench.count("control_recover") == 0)
        #expect(keys == [bench.keyring.made[0]])
    }
}

/// Setups, recoveries, forgettings and statuses over one another, the human's Allow at any moment,
/// and the app ended at any step: the host never has a key this phone lost.
struct ControlKeyOverlapTests {
    struct Random: RandomNumberGenerator, Sendable {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9e37_79b9_7f4a_7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
            z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
            return z ^ (z >> 31)
        }
    }

    /// What happened over all the seeds, so that a test of nothing does not pass.
    struct Tally: Sendable {
        var lockOuts: [UInt64] = []
        var twoPrompts: [UInt64] = []
        var replaced = 0
        var forgotten = 0
        var refusedTurns = 0
        var ended = 0

        mutating func add(_ other: Tally) {
            lockOuts += other.lockOuts
            twoPrompts += other.twoPrompts
            replaced += other.replaced
            forgotten += other.forgotten
            refusedTurns += other.refusedTurns
            ended += other.ended
        }
    }

    /// Each seed chooses what overlaps and when. The scheduler has its say too, so a seed that fails
    /// may take several runs to fail again.
    @Test(.timeLimit(.minutes(5)), arguments: [false, true])
    func theHostNeverHasAKeyThisPhoneLost(_ isFaulty: Bool) async throws {
        let first = ProcessInfo.processInfo.environment["CONTROL_SEED"].flatMap(UInt64.init) ?? .random(in: 0 ..< 1 << 32)
        let seeds = 2000
        print("overlap, \(isFaulty ? "faulty" : "honest") host: seeds from \(first), CONTROL_SEED=\(first) to repeat")
        let lanes = 64
        // Each lane tallies its own, so that the lanes share nothing.
        let tally = try await withThrowingTaskGroup(of: Tally.self) { group in
            for lane in 0..<lanes {
                group.addTask { [first, seeds, lanes, isFaulty] in
                    try await Self.tally(of: stride(from: lane, to: seeds, by: lanes), from: first, isFaulty)
                }
            }
            var total = Tally()
            for try await tally in group { total.add(tally) }
            return total
        }
        print("overlap: replaced \(tally.replaced), forgotten \(tally.forgotten), refused turns \(tally.refusedTurns), app ended \(tally.ended)")
        #expect(tally.lockOuts.isEmpty, "seeds \(tally.lockOuts.prefix(20)), \(tally.lockOuts.count) of \(seeds)")
        #expect(tally.twoPrompts.isEmpty, "seeds \(tally.twoPrompts.prefix(20))")
        #expect(tally.replaced > seeds / 10)
        #expect(tally.forgotten > seeds / 50)
        #expect(tally.refusedTurns > seeds / 20)
        #expect(tally.ended > seeds / 4)
    }

    private static func tally(of offsets: StrideTo<Int>, from first: UInt64, _ isFaulty: Bool) async throws -> Tally {
        var tally = Tally()
        for offset in offsets {
            let seed = first &+ UInt64(offset)
            let world = World(seed: seed, isFaulty: isFaulty)
            try await world.run()
            let (lockedOut, most, made, forgotten, refused, ended) = await world.outcome()
            if lockedOut { tally.lockOuts.append(seed) }
            if most > 1 { tally.twoPrompts.append(seed) }
            tally.replaced += made
            tally.forgotten += forgotten
            tally.refusedTurns += refused
            tally.ended += ended
        }
        return tally
    }

    /// One phone and one host, over two runs of the app.
    private final class World: Sendable {
        private let bench = ControlBench()
        private let isFaulty: Bool
        private let random: Mutex<Random>
        private let counts = Mutex((forgotten: 0, refused: 0, ended: 0))
        /// One for the phone, as the app has: a prompt still showing from a run that ended holds it.
        private let prompts = PromptTurn()

        init(seed: UInt64, isFaulty: Bool) {
            self.isFaulty = isFaulty
            random = Mutex(Random(state: seed))
        }

        private func pick(_ count: Int) -> Int { random.withLock { Int.random(in: 0..<count, using: &$0) } }

        private func pause() async {
            for _ in 0 ..< pick(12) { await Task.yield() }
        }

        /// Long enough for whole commands to run meanwhile.
        private func takeTime() async {
            // A prompt goes on when its caller has gone.
            let length = pick(8)
            if length > 0 { await Task { try? await Task.sleep(for: .milliseconds(length)) }.value }
        }

        func run() async throws {
            let host = bench.host
            let key = try await bench.keyring.make(for: bench.hostID)
            await host.pairDevice(bench.device)
            await host.setCapabilities(["events", "control-check"])
            await host.setControl { $0.key = key; $0.code = codeBytes; $0.required = true }
            bench.keyring.whileMaking { [self] in await takeTime() }
            bench.keyring.whileAsking { [self] in await takeTime() }
            for _ in 0..<2 { try await runOfTheApp() }
            // Whatever waits is allowed, and the app has its last word.
            await host.allowPendingControlIfAny()
            bench.keyring.whileMaking(nil)
            bench.keyring.whileAsking(nil)
        }

        private func runOfTheApp() async throws {
            let keyring = RunKeyring(bench.keyring)
            let access = ControlBench.access(keyring, bench.records, bench.clock, .milliseconds(40), KeyChanges(), prompts)
            let connection = bench.open(access: access)
            let endsEarly = pick(2) == 0
            await withTaskGroup(of: Void.self) { group in
                for _ in 0 ..< 3 + pick(4) {
                    let operation = pick(8)
                    let goes = pick(8) == 0
                    group.addTask { [self, access, connection, operation, goes] in
                        await perform(operation, access, connection, andGo: goes)
                    }
                }
                group.addTask { [self] in await human() }
                if isFaulty { group.addTask { [self] in await faults() } }
                if endsEarly {
                    group.addTask { [self, keyring, connection] in
                        for _ in 0 ..< self.pick(4) { await self.takeTime() }
                        keyring.end()
                        connection.close()
                        self.counts.withLock { $0.ended += 1 }
                    }
                }
            }
            if !endsEarly { _ = try? await access.status() }
            keyring.end()
            connection.close()
        }

        private func perform(_ operation: Int, _ access: ControlAccess, _ connection: RemoteHostConnection, andGo goes: Bool) async {
            let task = Task { await perform(operation, access, connection) }
            if goes {
                await takeTime()
                task.cancel()
            }
            await task.value
        }

        private func perform(_ operation: Int, _ access: ControlAccess, _ connection: RemoteHostConnection) async {
            if pick(2) == 0 { await takeTime() } else { await pause() }
            do {
                switch operation {
                case 0, 1: _ = try await access.setUp(scanned: await bench.host.shownControlSetup(for: bench.device.id))
                case 2, 3:
                    // A code made at the Mac for whichever key it has.
                    await bench.host.setControl { if $0.key != nil { $0.code = codeBytes } }
                    _ = try await access.recover(typed: typedCode)
                case 4: _ = try await connection.request(AnyChange(), from: ControlTap())
                case 5:
                    if try await access.forget(from: ControlTap()) == .forgotten { counts.withLock { $0.forgotten += 1 } }
                default: _ = try await access.status()
                }
            } catch ControlError.keyChangeRunning {
                counts.withLock { $0.refused += 1 }
            } catch {}
        }

        /// Allows whatever waits, without looking at the phone.
        private func human() async {
            for _ in 0..<8 {
                if pick(3) == 0 { await pause() } else { await takeTime() }
                if pick(3) == 0 { await bench.host.allowPendingControlIfAny() }
            }
        }

        private func faults() async {
            let commands = ["control_enroll", "control_recover", "control_forget", "control_status", "control_check"]
            for _ in 0 ..< 1 + pick(3) {
                let command = commands[pick(commands.count)]
                let fault: FakeControl.Fault = switch pick(8) {
                case 0: .dropBefore
                case 1: .dropAfter
                case 2: .garble
                case 3: .refuse("No", code: nil)
                case 4: .runThenRefuse
                case 5: .ignore
                case 6: .answer("{}")
                default: late(command)
                }
                await bench.host.fault(command, fault)
                await pause()
            }
        }

        /// Runs at once and answers late, or is lost and runs later.
        private func late(_ command: String) -> FakeControl.Fault {
            let (gate, hold) = AsyncStream<Void>.makeStream()
            Task { [self, hold] in
                for _ in 0 ..< 1 + pick(20) { await takeTime() }
                hold.finish()
            }
            // Lost, it runs even after the phone gave up on it, though not over a closed connection.
            return pick(2) == 0 ? .late(gate) : .lost(gate)
        }

        func outcome() async -> (lockedOut: Bool, most: Int, replaced: Int, forgotten: Int, refused: Int, ended: Int) {
            let keys = bench.keyring.keys(for: bench.hostID)
            let key = await bench.host.control.key.map(KeyID.init(publicKey:))
            let counts = counts.withLock { $0 }
            let wasReplaced = key != nil && key != bench.keyring.made.first
            return (key.map { !keys.contains($0) } ?? false, bench.keyring.mostPrompting, wasReplaced ? 1 : 0, counts.forgotten, counts.refused, counts.ended)
        }
    }
}
