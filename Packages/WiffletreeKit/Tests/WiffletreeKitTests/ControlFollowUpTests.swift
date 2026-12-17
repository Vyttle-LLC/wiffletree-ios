import Foundation
import Testing
@testable import WiffletreeKit

/// What the app's screens rely on of the check: a forgetting a later check undoes, one prompt's
/// turn held by the face alone, a key that never left, and a change that stays refused.
@Suite(.timeLimit(.minutes(1)))
struct ControlFollowUpTests: Sendable {
    private let bench = ControlBench()

    private var keys: [KeyID] { bench.keyring.keys(for: bench.hostID) }

    private func send(_ connection: RemoteHostConnection, id: String, tap: ControlTap = ControlTap()) async throws -> Message {
        try await connection.request(SendCommand(id: id, recipient: "c1", body: "Hi"), from: tap)
    }

    // MARK: - A forgetting that a later check undoes

    /// The forgetting was lost, a check with the key then passed, and later a Forget at the host was
    /// not saved: the key stays here, since the host counts it again once it restarts.
    @Test func aCheckAfterAnUnconfirmedForgettingKeepsTheKey() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.fault("control_forget", .dropBefore)
        #expect(try await bench.access.forget(from: ControlTap()) == .unconfirmed)
        try await bench.afterReconnect(connection)
        await bench.host.setControl { $0.now += FakeControl.life }
        _ = try await send(connection, id: "m2")
        #expect(bench.prompts == 2)
        // The host's Forget was not saved: it denies the key, so its status names none.
        await bench.host.setControl { $0.key = nil }
        _ = try await bench.access.status()
        #expect(keys.count == 1)
    }

    /// The same, inside the token's life: the new connection's resume passed, which proves the key
    /// is still in force, and no check follows.
    @Test func aResumeAfterAnUnconfirmedForgettingKeepsTheKey() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.fault("control_forget", .dropBefore)
        #expect(try await bench.access.forget(from: ControlTap()) == .unconfirmed)
        try await bench.afterReconnect(connection)
        _ = try await send(connection, id: "m2")
        #expect(await bench.count("control_resume") == 1)
        #expect(bench.prompts == 1)
        await bench.host.setControl { $0.key = nil }
        _ = try await bench.access.status()
        #expect(keys.count == 1)
    }

    // MARK: - The prompt's turn

    /// Another prompt shows: the status and the nonce are asked for meanwhile, and the face waits.
    @Test func theTurnIsTakenOnlyForTheFace() async throws {
        let prompts = PromptTurn()
        let access = ControlBench.access(bench.keyring, bench.records, bench.clock, .seconds(30), KeyChanges(), prompts)
        let key = try await bench.keyring.make(for: bench.hostID)
        await bench.host.setControl { control in
            control.required = true
            control.key = key
        }
        await bench.host.pairDevice(bench.device)
        await bench.host.setCapabilities(["events", "control-check"])
        let connection = bench.open(access: access)
        defer { connection.close() }
        let (gate, open) = AsyncStream<Void>.makeStream()
        let other = Task { try await prompts.hold { await outlast(gate) } }
        let sending = Task { try await send(connection, id: "m1") }
        try await eventually { await bench.count("control_nonce") == 1 }
        #expect(bench.prompts == 0)
        open.finish()
        _ = try await other.value
        #expect(try await sending.value.id == "m1")
        #expect(bench.prompts == 1)
        #expect(await bench.count("control_nonce") == 1)
    }

    /// A nonce that grew old while the turn was waited for is asked for again.
    @Test func aNonceThatAgedInTheQueueIsAskedForAgain() async throws {
        let prompts = PromptTurn()
        let access = ControlBench.access(bench.keyring, bench.records, bench.clock, .seconds(30), KeyChanges(), prompts)
        let key = try await bench.keyring.make(for: bench.hostID)
        await bench.host.setControl { control in
            control.required = true
            control.key = key
        }
        await bench.host.pairDevice(bench.device)
        await bench.host.setCapabilities(["events", "control-check"])
        let connection = bench.open(access: access)
        defer { connection.close() }
        let (gate, open) = AsyncStream<Void>.makeStream()
        let other = Task { try await prompts.hold { await outlast(gate) } }
        let sending = Task { try await send(connection, id: "m1") }
        try await eventually { await bench.count("control_nonce") == 1 }
        bench.clock.advance(ControlAccess.freshNonce)
        open.finish()
        _ = try await other.value
        #expect(try await sending.value.id == "m1")
        #expect(await bench.count("control_nonce") == 2)
        #expect(bench.prompts == 1)
    }

    /// The person left while the face was asked: it ends as a cancellation, and is not sent again.
    @Test func aChangeWhoseAskerLeftDuringThePromptIsNotSentAgain() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let (gate, open) = AsyncStream<Void>.makeStream()
        bench.keyring.whileAsking { await outlast(gate) }
        let sending = Task { try await send(connection, id: "m1") }
        try await eventually { bench.prompts == 1 }
        sending.cancel()
        await #expect(throws: CancellationError.self) { try await sending.value }
        open.finish()
        #expect(await bench.count("send") == 1)
    }

    // MARK: - A key that never left

    /// The connection ended while the key was made: nothing was sent, and the key goes.
    @Test(arguments: ["setUp", "recover"])
    func aKeyWhoseConnectionEndedBeforeItLeftIsDeleted(_ change: String) async throws {
        let connection = await bench.connect()
        defer { connection.close() }
        try await bench.afterReconnect(connection)
        let hellos = await bench.host.control.hellos.count
        bench.keyring.whileMaking { [bench] in
            bench.keyring.whileMaking(nil)
            await bench.host.dropConnections()
            try? await eventually { await bench.host.control.hellos.count > hellos }
        }
        await #expect(throws: ConnectionError.notConnected) {
            if change == "setUp" {
                _ = try await bench.access.setUp(scanned: await bench.host.openControlSetup(for: bench.device.id))
            } else {
                _ = try await bench.access.recover(typed: "TMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-YR")
            }
        }
        #expect(keys.isEmpty)
        #expect(await bench.count("control_enroll") + bench.count("control_recover") == 0)
    }

    // MARK: - Telling the setup

    /// A status asked for before the request was sent vouches for nothing.
    @Test func aStatusAskedBeforeTheRequestVouchesForNothing() async throws {
        let connection = await bench.connect()
        defer { connection.close() }
        try await bench.afterReconnect(connection)
        let early = try await bench.access.status()
        bench.clock.advance(.milliseconds(10))
        var setup = try await bench.access.setUp(scanned: await bench.host.openControlSetup(for: bench.device.id))
        let pending = try #require(await bench.host.control.pendingKey)
        let answer = ControlAnswer(status: try controlStatus(keyID: nil, pending: KeyID(publicKey: pending)), askedAt: early.askedAt)
        setup.told(answer)
        #expect(setup.vouch(at: early.askedAt) == .unknown)
    }

    /// What the app sends again by itself never prompts: one that needs a check stays refused.
    @Test func aTapWithoutPromptNeverPrompts() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        await #expect(throws: ConnectionError.refused(FakeControl.words, .faceIDNeeded)) {
            _ = try await send(connection, id: "m1", tap: .withoutPrompt())
        }
        #expect(bench.prompts == 0)
        #expect(await bench.count("send") == 1)
    }

    /// Each prompt says what the tap was for.
    @Test func thePromptSaysWhatTheTapWasFor() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        _ = try await send(connection, id: "m1", tap: ControlTap(reason: "Face ID to send to Tide alerts"))
        #expect(bench.keyring.reasons == ["Face ID to send to Tide alerts"])
    }
}
