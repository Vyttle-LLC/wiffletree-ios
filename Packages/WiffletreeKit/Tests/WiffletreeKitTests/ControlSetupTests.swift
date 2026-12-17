import Foundation
import Testing
@testable import WiffletreeKit

func controlStatus(
    required: Bool = true, number: UInt64? = 7, change: String? = "aa", keyID: KeyID? = nil, pending: KeyID? = nil
) throws -> ControlStatus {
    var json: [String: Any] = [
        "required": required, "available": true, "standing": keyID == nil ? "no_key" : "face_id", "code_made": false,
        "key_id": keyID.map { $0.hex as Any } ?? NSNull(), "pending_key_id": pending.map { $0.hex as Any } ?? NSNull(), "ends_in_ms": NSNull()
    ]
    if let number { json["switch_number"] = number }
    if let change { json["switch_change"] = String(repeating: change, count: 16) }
    return try HostJSON.decoder.decode(ControlStatus.self, from: JSONSerialization.data(withJSONObject: json))
}

/// What the phone may say of the request that waits at the host.
struct ControlVouchTests {
    private let start = ContinuousClock.now
    private let key = DeviceKey().id
    private let other = DeviceKey().id

    private func setup(codeWasUsed: Bool = false) -> ControlSetup { ControlSetup(keyID: key, codeWasUsed: codeWasUsed, sentAt: start) }

    private func answer(_ pending: KeyID?, inForce: KeyID? = nil, after: Duration = .zero) throws -> ControlAnswer {
        ControlAnswer(status: try controlStatus(keyID: inForce, pending: pending), askedAt: start + after)
    }

    @Test func nothingIsSaidBeforeTheHostSays() {
        #expect(setup().vouch(at: start) == .unknown)
    }

    @Test(arguments: [(0, true), (4499, true), (4500, true), (4501, false), (4600, false), (3_600_000, false)] as [(Int, Bool)])
    func anAnswerVouchesFor4500Milliseconds(_ age: Int, _ vouches: Bool) throws {
        var setup = setup()
        setup.told(try answer(key))
        #expect(setup.vouch(at: start + .milliseconds(age)) == (vouches ? .hasOurKey : .unknown))
    }

    @Test func anotherKeyIsToBeDeclinedAndNoneMeansItEnded() throws {
        var setup = setup()
        setup.told(try answer(other))
        #expect(setup.vouch(at: start) == .decline)
        setup.told(try answer(nil, after: .seconds(1)))
        #expect(setup.vouch(at: start + .seconds(1)) == .ended)
        setup.told(try answer(nil, inForce: other, after: .seconds(2)))
        #expect(setup.vouch(at: start + .seconds(2)) == .ended)
        setup.told(try answer(nil, inForce: key, after: .seconds(3)))
        #expect(setup.vouch(at: start + .seconds(3)) == .allowed)
    }

    /// One id that only begins as ours is another's.
    @Test func theWholeIDIsCompared() throws {
        let twin = try #require(KeyID(hex: String(key.hex.dropLast()) + (key.hex.hasSuffix("0") ? "1" : "0")))
        #expect(twin.short == key.short)
        var setup = setup()
        setup.told(try answer(twin))
        #expect(setup.vouch(at: start) == .decline)
    }

    @Test func aUsedCodeIsToBeDeclinedWhateverTheHostSays() throws {
        var setup = setup(codeWasUsed: true)
        #expect(setup.vouch(at: start) == .decline)
        setup.told(try answer(key))
        #expect(setup.vouch(at: start) == .decline)
        setup.told(try answer(nil, inForce: key))
        #expect(setup.vouch(at: start) == .decline)
    }

    @Test func anErrorVouchesForNothingAndAnAnswerStillOnItsWayNeither() throws {
        var setup = setup()
        setup.told(try answer(key))
        setup.failed(at: start + .seconds(1))
        #expect(setup.vouch(at: start + .seconds(1)) == .unknown)
        setup.told(try answer(key, after: .milliseconds(900)))
        #expect(setup.vouch(at: start + .seconds(1)) == .unknown)
        setup.told(try answer(key, after: .seconds(1)))
        #expect(setup.vouch(at: start + .seconds(1)) == .hasOurKey)
    }

    @Test func anOlderAnswerNeverTakesANewerOnesPlace() throws {
        var setup = setup()
        setup.told(try answer(other, after: .seconds(2)))
        setup.told(try answer(key, after: .seconds(1)))
        #expect(setup.vouch(at: start + .seconds(2)) == .decline)
    }
}

@Suite(.timeLimit(.minutes(1)))
struct ControlSetupTests: Sendable {
    private let bench = ControlBench()

    private func code() async -> String { await bench.host.openControlSetup(for: bench.device.id) }

    @Test func aRightScanIsTakenAndTheHostSaysWhoseKeyWaits() async throws {
        let connection = await bench.connect()
        defer { connection.close() }
        var setup = try await bench.access.setUp(scanned: await code())
        #expect(!setup.codeWasUsed)
        #expect(await bench.host.control.pendingKey.map(KeyID.init(publicKey:)) == setup.keyID)
        #expect(setup.vouch(at: bench.clock.instant) == .unknown)
        setup.told(try await bench.access.status())
        #expect(setup.vouch(at: bench.clock.instant) == .hasOurKey)
        #expect(bench.prompts == 0)
    }

    /// 4.6 s from the asking, though the answer only just came: a slow host, or a suspension.
    @Test func aStatusesAgeCountsFromTheAsking() async throws {
        let connection = await bench.connect()
        defer { connection.close() }
        var setup = try await bench.access.setUp(scanned: await code())
        try await eventually { await bench.count("control_status") == 1 }
        let (gate, hold) = AsyncStream<Void>.makeStream()
        await bench.host.fault("control_status", .late(gate))
        async let answer = bench.access.status()
        defer { hold.finish() }
        try await eventually { await bench.count("control_status") == 2 }
        bench.clock.advance(.milliseconds(4600))
        hold.finish()
        setup.told(try await answer)
        #expect(setup.vouch(at: bench.clock.instant) == .unknown)
        setup.told(try await bench.access.status())
        #expect(setup.vouch(at: bench.clock.instant) == .hasOurKey)
    }

    @Test func everyCodeForSomethingElseIsRefusedBeforeAnythingIsMadeOrSent() async throws {
        let connection = await bench.connect()
        defer { connection.close() }
        try await eventually { await bench.count("control_status") == 1 }
        let mine = await code()
        let wrong: [(String, ControlError)] = [
            (mine.replacingOccurrences(of: "control_secret", with: "terminal_secret"), .notASetupCode),
            (await bench.host.openSetup(secret: Data(count: 16), for: bench.device.id), .notASetupCode),
            (await bench.host.openControlSetup(for: bench.device.id, host: DeviceKey().id), .setupCodeForAnotherHost),
            (await bench.host.openControlSetup(for: DeviceKey().id), .setupCodeForAnotherDevice),
            (mine.replacingOccurrences(of: bench.hostID.hex, with: bench.device.id.hex), .setupCodeForAnotherHost),
            ("https://example.com", .notASetupCode), ("", .notASetupCode), ("{}", .notASetupCode),
            (#"{"control_secret": "AAAA", "host_id": "\#(bench.hostID.hex)", "device_id": "\#(bench.device.id.hex)"}"#, .notASetupCode)
        ]
        for (text, error) in wrong {
            await #expect(throws: error) { _ = try await bench.access.setUp(scanned: text) }
        }
        #expect(bench.keyring.made.isEmpty)
        #expect(await bench.count("control_enroll") == 0)
    }

    @Test func eachSetupMakesAFreshKey() async throws {
        let connection = await bench.connect()
        defer { connection.close() }
        let first = try await bench.access.setUp(scanned: await code())
        let second = try await bench.access.setUp(scanned: await code())
        #expect(first.keyID != second.keyID)
        #expect(await Set(bench.host.control.sentKeys).count == 2)
        // The first may still be waiting, for all the phone knows, so it stays.
        #expect(bench.keyring.keys(for: bench.hostID) == [first.keyID, second.keyID])
    }

    @Test func aUsedCodeSaysDeclineAndItsKeyGoes() async throws {
        let connection = await bench.connect()
        defer { connection.close() }
        let scanned = await code()
        await bench.host.setControl { $0.pendingKey = DeviceKey().publicKey }
        let setup = try await bench.access.setUp(scanned: scanned)
        #expect(setup.codeWasUsed && setup.vouch(at: bench.clock.instant) == .decline)
        #expect(bench.keyring.keys(for: bench.hostID).isEmpty)
        #expect(await bench.host.control.otherKeyOffered)
    }

    @Test func aRefusedCodeLeavesTheKeyInForce() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let old = bench.keyring.made[0]
        let scanned = await code()
        await bench.host.setControl { $0.setupSecret = nil }
        await #expect(throws: ConnectionError.commandFailed("That code no longer works. Show a new one on Studio Mac")) {
            _ = try await bench.access.setUp(scanned: scanned)
        }
        #expect(bench.keyring.keys(for: bench.hostID) == [old])
    }

    /// The human may allow it yet, so it stays, and nothing is sent again.
    @Test func aLostReplyKeepsTheKeyAndVouchesForNothing() async throws {
        let connection = await bench.connect()
        defer { connection.close() }
        let scanned = await code()
        await bench.host.fault("control_enroll", .dropAfter)
        await #expect(throws: ConnectionError.self) { _ = try await bench.access.setUp(scanned: scanned) }
        try await bench.afterReconnect(connection)
        #expect(bench.keyring.keys(for: bench.hostID) == bench.keyring.made)
        #expect(await bench.count("control_enroll") == 1)
        await bench.host.allowPendingControl()
        #expect(try await bench.access.status().status.keyID == bench.keyring.made[0])
    }

    /// Not at `waiting`, nor at Allow, but only once a status names the new key.
    @Test func theOldKeyGoesOnlyOnceTheStatusNamesTheNew() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        let old = bench.keyring.made[0]
        let setup = try await bench.access.setUp(scanned: await code())
        #expect(bench.keyring.keys(for: bench.hostID) == [old, setup.keyID])
        _ = try await bench.access.status()
        #expect(bench.keyring.keys(for: bench.hostID) == [old, setup.keyID])
        await bench.host.allowPendingControl()
        #expect(bench.keyring.keys(for: bench.hostID) == [old, setup.keyID])
        _ = try await bench.access.status()
        #expect(bench.keyring.keys(for: bench.hostID) == [setup.keyID])
    }

    /// The host has none in force, as while a key is denied: nothing here goes.
    @Test func noKeyInForceDeletesNothing() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        await bench.host.setControl { $0.key = nil }
        _ = try await bench.access.status()
        await bench.host.setControl { $0.key = DeviceKey().publicKey }
        _ = try await bench.access.status()
        #expect(bench.keyring.keys(for: bench.hostID).count == 1)
    }

    @Test func aReplyThatSaysBothIsAUsedCode() throws {
        let both = Data(#"{"waiting": {}, "already_used": {}}"#.utf8)
        guard case .alreadyUsed = try HostJSON.decoder.decode(ControlEnrollCommand.Reply.self, from: both) else {
            Issue.record("taken as waiting")
            return
        }
        #expect(throws: (any Error).self) { try HostJSON.decoder.decode(ControlEnrollCommand.Reply.self, from: Data("{}".utf8)) }
    }

    // MARK: - Forget

    @Test func forgettingIsCheckedAndThenTheKeysGo() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        #expect(try await bench.access.forget(from: ControlTap()) == .forgotten)
        #expect(bench.prompts == 1)
        #expect(await bench.count("control_forget") == 2)
        #expect(await bench.host.control.key == nil)
        #expect(bench.keyring.keys(for: bench.hostID).isEmpty)
        // The token is as dead as the key.
        try await bench.reconnect(connection)
        #expect(await bench.count("control_resume") == 0)
    }

    @Test func forgettingRefusedOrCancelledKeepsTheKeysAndLostIsSentOnce() async throws {
        let connection = try await bench.required()
        defer { connection.close() }
        bench.keyring.cancel(true)
        await #expect(throws: SoftwareKeyring.Cancelled.self) { try await bench.access.forget(from: ControlTap()) }
        bench.keyring.cancel(false)
        #expect(bench.keyring.keys(for: bench.hostID).count == 1)
        await bench.host.fault("control_forget", .refuse(FakeControl.words, code: "\"face_id_needed\""), .dropAfter)
        #expect(try await bench.access.forget(from: ControlTap()) == .unconfirmed)
        try await bench.afterReconnect(connection)
        // The host had done it, which the next connection's status says.
        try await eventually { bench.keyring.keys(for: bench.hostID).isEmpty }
        #expect(await bench.count("control_forget") == 3)
    }

    /// Only `{}` is the contract's reply, though the host has forgotten.
    @Test(arguments: ["7", "[]", #"{"forgotten": true}"#, "null", #""""#, "true", "[{}]"])
    func anyOtherReplyForgetsNothingHere(_ reply: String) async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.setControl { $0.key = nil }
        await bench.host.fault("control_forget", .answer(reply))
        #expect(try await bench.access.forget(from: ControlTap()) == .unconfirmed)
        #expect(bench.keyring.keys(for: bench.hostID).count == 1)
    }

    /// The reply is right, and the host has the key still.
    @Test func aForgettingTheStatusContradictsKeepsTheKeys() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.fault("control_forget", .answer("{}"))
        #expect(try await bench.access.forget(from: ControlTap()) == .unconfirmed)
        #expect(bench.keyring.keys(for: bench.hostID).count == 1)
    }

    @Test func aForgettingThatLeavesARequestKeepsTheKeys() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        _ = try await bench.access.setUp(scanned: await code())
        await bench.host.setControl { $0.key = nil }
        await bench.host.fault("control_forget", .answer("{}"))
        #expect(try await bench.access.forget(from: ControlTap()) == .unconfirmed)
        #expect(bench.keyring.keys(for: bench.hostID).count == 2)
    }

    @Test(arguments: [FakeControl.Fault.refuse("The store could not be read", code: nil), .garble])
    func aForgettingWhoseStatusFailsKeepsTheKeys(_ fault: FakeControl.Fault) async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.fault("control_status", fault)
        #expect(try await bench.access.forget(from: ControlTap()) == .unconfirmed)
        #expect(bench.keyring.keys(for: bench.hostID).count == 1)
    }

    /// The host has another device's key by now, which is none of these.
    @Test func aStatusThatNamesAnotherKeyHasForgottenThese() async throws {
        let connection = try await bench.checked()
        defer { connection.close() }
        await bench.host.setControl { $0.key = DeviceKey().publicKey }
        await bench.host.fault("control_forget", .answer("{}"))
        #expect(try await bench.access.forget(from: ControlTap()) == .forgotten)
        #expect(bench.keyring.keys(for: bench.hostID).isEmpty)
    }

    // MARK: - The status

    @Test func theStatusIsRead() throws {
        let json = """
            {"required": true, "switch_number": 9, "switch_change": "\(String(repeating: "0f", count: 16))", "available": false,
             "standing": "not_required", "key_id": null, "pending_key_id": null, "ends_in_ms": 1500, "code_made": true, "later": {}}
            """
        let status = try HostJSON.decoder.decode(ControlStatus.self, from: Data(json.utf8))
        #expect(status.required)
        #expect(status.switchNumber == 9)
        #expect(status.switchChange == String(repeating: "0f", count: 16))
        #expect(!status.available)
        #expect(status.standing == .notRequired)
        #expect(status.keyID == nil)
        #expect(status.pendingKeyID == nil)
        #expect(status.endsIn == Duration.milliseconds(1500))
        #expect(status.codeMade)
    }

    @Test(arguments: [
        #""switch_number": -1"#, #""switch_number": "7""#, #""switch_number": 1.5"#, #""switch_change": "zz""#, #""switch_change": 7"#,
        #""key_id": "59a8b14f""#, #""pending_key_id": true"#, #""required": "true""#
    ])
    func anOddStatusIsNoAnswer(_ field: String) {
        let fields = [
            #""required": true"#, #""available": true"#, #""standing": "face_id""#, #""key_id": null"#, #""pending_key_id": null"#,
            #""ends_in_ms": null"#, #""code_made": true"#, #""switch_number": 7"#, #""switch_change": null"#
        ].filter { !$0.hasPrefix(String(field.prefix(while: { $0 != ":" }))) }
        let json = "{" + (fields + [field]).joined(separator: ", ") + "}"
        #expect(throws: (any Error).self) { try HostJSON.decoder.decode(ControlStatus.self, from: Data(json.utf8)) }
    }
}

@Suite(.timeLimit(.minutes(1)))
struct ControlRecoveryTests: Sendable {
    private let bench = ControlBench()
    private let typed = "tmtp n2n9 fjvy obmf xdkp me9y yr"
    private let bytes = Data(hex: "d5356a8aa97cb7e02e8feb676a393ef6")!

    private func connect() async throws -> RemoteHostConnection {
        let connection = try await bench.required()
        await bench.host.setControl { [bytes] in $0.code = bytes }
        return connection
    }

    private var keys: [KeyID] { bench.keyring.keys(for: bench.hostID) }

    @Test func aRecoveryIsOneOnceTheStatusSaysSo() async throws {
        let connection = try await connect()
        defer { connection.close() }
        let recovery = try await bench.access.recover(typed: typed)
        let new = try #require(bench.keyring.made.last)
        #expect(recovery == .recovered(new))
        #expect(keys == [new])
        #expect(await bench.host.control.code == nil)
        // It checks nothing: the next change asks, with the new key.
        _ = try await connection.request(AnyChange(), from: ControlTap())
        #expect(bench.keyring.promptedKeys == [new])
    }

    @Test func aTokenOfTheKeyBeforeIsNotSentAgain() async throws {
        let connection = try await connect()
        defer { connection.close() }
        _ = try await connection.request(AnyChange(), from: ControlTap())
        _ = try await bench.access.recover(typed: typed)
        try await bench.reconnect(connection)
        #expect(await bench.count("control_resume") == 0)
    }

    @Test func aWrongCodeKeepsTheKeyInForceAndDropsTheNew() async throws {
        let connection = try await connect()
        defer { connection.close() }
        await bench.host.setControl { $0.code = Data(count: 16) }
        #expect(try await bench.access.recover(typed: typed) == .refused("That recovery code doesn't work"))
        #expect(keys == [bench.keyring.made[0]])
        #expect(await bench.host.control.key.map(KeyID.init(publicKey:)) == keys[0])
    }

    @Test(arguments: ["TMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-YS", "TMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-Y", "TMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-YR0", "UMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-YR", ""])
    func whatIsNotACodeMakesAndSendsNothing(_ text: String) async throws {
        let connection = try await connect()
        defer { connection.close() }
        let error = await #expect(throws: ControlError.self) { _ = try await bench.access.recover(typed: text) }
        #expect(error == (text.hasSuffix("YS") ? .wrongRecoveryCode : .notARecoveryCode))
        #expect(await bench.count("control_recover") == 0)
        #expect(bench.keyring.made.count == 1)
    }

    /// The reply lost after the host took it. The connection is back at once, or not yet.
    @Test func aLostReplyAndAStatusThatNamesTheNewKeyHaveRecovered() async throws {
        let connection = try await connect()
        defer { connection.close() }
        await bench.host.fault("control_recover", .dropAfter)
        let recovery = try await bench.access.recover(typed: typed)
        let new = try #require(bench.keyring.made.last)
        #expect([.recovered(new), .unconfirmed(new)].contains(recovery))
        try await bench.afterReconnect(connection)
        #expect(try await bench.access.status().status.keyID == new)
        #expect(keys == [new])
        #expect(await bench.count("control_recover") == 1)
    }

    /// Garbled rather than lost, so that the status surely is asked and answered.
    @Test func anUnreadableReplyAndAStatusThatNamesTheNewKeyHaveRecovered() async throws {
        let connection = try await connect()
        defer { connection.close() }
        await bench.host.fault("control_recover", .garble)
        let recovery = try await bench.access.recover(typed: typed)
        #expect(recovery == .recovered(bench.keyring.made[1]))
        #expect(keys == [bench.keyring.made[1]])
    }

    /// The host never answers, or the connection drops before it ran it: lost, and not refused. The
    /// status that follows names the old key, or fails.
    @Test(arguments: [FakeControl.Fault.ignore, .dropBefore], [true, false])
    func aRecoveryThatWasReallyLostKeepsTheNewKey(_ fault: FakeControl.Fault, _ statusFails: Bool) async throws {
        let bench = ControlBench(limit: .milliseconds(500))
        let connection = try await bench.required()
        defer { connection.close() }
        await bench.host.setControl { [bytes] in $0.code = bytes }
        await bench.host.fault("control_recover", fault)
        if statusFails { for _ in 0..<2 { await bench.host.fault("control_status", .refuse("The store could not be read", code: nil)) } }
        let made: @Sendable () -> [KeyID] = { [bench] in bench.keyring.made }
        #expect(try await bench.access.recover(typed: typed) == .unconfirmed(made()[1]))
        #expect(bench.keyring.keys(for: bench.hostID) == made())
        try await bench.afterReconnect(connection)
        await bench.host.setControl { $0.faults["control_status"] = nil }
        // Once a status names the old key, they are both still here.
        #expect(try await bench.access.status().status.keyID == made()[0])
        #expect(bench.keyring.keys(for: bench.hostID) == made())
        #expect(await bench.count("control_recover") == 1)
    }

    /// The host may yet run it, so the new key stays, and nothing is said of the code.
    @Test func anUnreadableReplyAndAStatusThatNamesTheOldKeyIsUnconfirmed() async throws {
        let connection = try await connect()
        defer { connection.close() }
        await bench.host.fault("control_recover", .answer("7"))
        #expect(try await bench.access.recover(typed: typed) == .unconfirmed(bench.keyring.made[1]))
        #expect(keys == bench.keyring.made)
        _ = try await bench.access.status()
        #expect(keys == bench.keyring.made)
        #expect(await bench.count("control_recover") == 1)
    }

    @Test func aReplyAndAStatusThatFailsIsUnconfirmed() async throws {
        let connection = try await connect()
        defer { connection.close() }
        await bench.host.fault("control_status", .refuse("The store could not be read", code: nil))
        #expect(try await bench.access.recover(typed: typed) == .unconfirmed(bench.keyring.made[1]))
        #expect(keys == bench.keyring.made)
        // The next status settles it.
        _ = try await bench.access.status()
        #expect(keys == [bench.keyring.made[1]])
    }

    /// A reply that says recovered is not enough while the host names the old key.
    @Test func aReplyTheStatusContradictsIsUnconfirmed() async throws {
        let connection = try await connect()
        defer { connection.close() }
        await bench.host.fault("control_recover", .answer(#"{"recovered": {"key_id": "\#(DeviceKey().id.hex)"}}"#))
        #expect(try await bench.access.recover(typed: typed) == .unconfirmed(bench.keyring.made[1]))
        #expect(keys == bench.keyring.made)
    }

    @Test func aRefusalAndAStatusThatFailsDropsNoKey() async throws {
        let connection = try await connect()
        defer { connection.close() }
        await bench.host.setControl { $0.code = nil }
        await bench.host.fault("control_status", .refuse("The store could not be read", code: nil))
        #expect(try await bench.access.recover(typed: typed) == .refused("That recovery code doesn't work"))
        #expect(keys == bench.keyring.made)
    }

    /// A setup's key that waits while a newer one is recovered may yet be allowed.
    @Test func aKeyThatWaitsOutlivesARecovery() async throws {
        let connection = try await connect()
        defer { connection.close() }
        let setup = try await bench.access.setUp(scanned: await bench.host.openControlSetup(for: bench.device.id))
        let recovered = try await bench.access.recover(typed: typed)
        let new = try #require(bench.keyring.made.last)
        #expect(recovered == .recovered(new) && keys == [setup.keyID, new])
        await bench.host.allowPendingControl()
        _ = try await connection.request(AnyChange(), from: ControlTap())
        #expect(bench.keyring.promptedKeys == [setup.keyID])
    }

    @Test func eachRecoveryMakesAFreshKey() async throws {
        let connection = try await connect()
        defer { connection.close() }
        await bench.host.setControl { $0.code = nil }
        _ = try await bench.access.recover(typed: typed)
        _ = try await bench.access.recover(typed: typed)
        #expect(Set(bench.keyring.made).count == 3)
        let sent = await bench.received("control_recover")
        #expect(sent.count == 2 && sent[0] != sent[1])
    }
}
