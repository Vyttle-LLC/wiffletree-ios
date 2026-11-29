import CryptoKit
import Foundation
import Testing
@testable import WiffletreeKit

@Suite(.timeLimit(.minutes(1)))
struct TerminalSetupTests {
    private let host = FakeHost()
    private let device = DeviceKey()
    private let terminals = TerminalAccess()
    private let store = InMemoryPairedHostStore()
    private let key = SoftwareSigner().publicKey
    private let secret = Data("0123456789abcdef".utf8)
    private let refused = TerminalEnrollment.refused("That code no longer works. Show a new one on Studio Mac")

    private func connect(as device: DeviceKey? = nil, terminals: TerminalAccess? = nil) async -> RemoteHostConnection {
        let device = device ?? self.device
        await host.pairDevice(device)
        await host.offer(["events", "terminal"])
        let paired = PairedHost(name: host.name, publicKey: host.publicKey, addresses: [HostAddress(host: "studio.local")], level: .control)
        store.save(paired)
        return RemoteHostConnection(
            host: paired, deviceKey: device, store: store, appVersion: "1.0",
            dialer: FakeDialer(["studio.local": .answer], host: host), terminals: terminals ?? self.terminals
        )
    }

    /// A proof put together here, over whatever is given.
    private func proof(
        _ key: Data, host hostID: Data? = nil, device deviceID: Data? = nil, label: String = "wiffletree-terminal-enroll-v1",
        secret: Data? = nil, lengths: Bool = true
    ) -> Data {
        var message = Data(label.utf8)
        for field in [key, hostID ?? host.id.bytes, deviceID ?? device.id.bytes] {
            if lengths { message += [0, 0, 0, UInt8(field.count)] }
            message += field
        }
        return Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: secret ?? self.secret)))
    }

    private func send(_ key: Data, _ proof: Data, over connection: RemoteHostConnection) async throws -> TerminalEnrollCommand.Reply {
        try await connection.terminalLink().terminalRequest(TerminalEnrollCommand(publicKey: TerminalBytes(key), proof: TerminalBytes(proof)))
    }

    private var pendingKey: Data? {
        get async { await host.terminals.setup?.key }
    }

    private func flipped(_ data: Data) -> Data {
        var data = data
        data[data.startIndex] ^= 1
        return data
    }

    // MARK: - The proof

    @Test func theProofCoversTheLabelThenEachFieldBehindItsLength() async throws {
        let code = try TerminalSetupCode(scanned: await host.openSetup(secret: secret, for: device.id))
        #expect(code.proof(publicKey: key) == proof(key))
        // 29 of label, then 65, 32 and 32, each behind 4 of length.
        #expect(TerminalSetupCode.message(publicKey: key, hostID: host.id, deviceID: device.id).count == 170)
    }

    @Test func checkingACodeRefusesOneForSomethingElseAndAsksNothingOfTheHost() async throws {
        let connection = await connect()
        defer { connection.close() }
        try await terminals.check(scanned: await host.openSetup(secret: secret, for: device.id))
        let another = await host.openSetup(secret: secret, for: DeviceKey().id)
        await #expect(throws: TerminalError.setupCodeForAnotherDevice) { try await terminals.check(scanned: another) }
        await #expect(throws: TerminalError.notASetupCode) { try await terminals.check(scanned: "https://example.com") }
        #expect(await pendingKey == nil)
    }

    @Test func aRightProofIsTakenAndEnablesNothing() async throws {
        let connection = await connect()
        defer { connection.close() }
        let code = await host.openSetup(secret: secret, for: device.id)
        #expect(try await terminals.enroll(scanned: code, publicKey: key) == .waiting)
        #expect(await pendingKey == key)
        let status = try await terminals.status()
        #expect(status.pendingKeyID == KeyID(publicKey: key) && !status.enabled && status.keyID == nil)
    }

    /// Another code forgets this key's request; the status then names whichever key proved that one.
    @Test func theStatusNamesWhoseRequestWaits() async throws {
        let connection = await connect()
        defer { connection.close() }
        let mine = await host.openSetup(secret: secret, for: device.id)
        #expect(try await terminals.enroll(scanned: mine, publicKey: key) == .waiting)
        let anothers = await host.openSetup(secret: Data("another secret!!".utf8), for: device.id)
        #expect(try await terminals.status().pendingKeyID == nil)
        let otherKey = SoftwareSigner().publicKey
        #expect(try await terminals.enroll(scanned: anothers, publicKey: otherKey) == .waiting)
        #expect(try await terminals.status().pendingKeyID == KeyID(publicKey: otherKey))
    }

    @Test(arguments: ["\"3f2a91c0\"", "true", "\"\""])
    func aPendingKeyThatIsNotAWholeIDIsNotRead(_ pending: String) {
        let json = #"{"enabled": false, "pending_key_id": \#(pending), "key_id": null, "network_allowed": true, "sessions": []}"#
        #expect(throws: (any Error).self) { try HostJSON.decoder.decode(TerminalStatus.self, from: Data(json.utf8)) }
    }

    @Test func theOldPendingFieldIsNotRead() throws {
        let json = #"{"enabled": false, "pending": true, "pending_key_id": null, "key_id": null, "network_allowed": true, "sessions": []}"#
        #expect(try HostJSON.decoder.decode(TerminalStatus.self, from: Data(json.utf8)).pendingKeyID == nil)
    }

    @Test func eachFieldChangedBreaksTheProof() async throws {
        let connection = await connect()
        defer { connection.close() }
        _ = await host.openSetup(secret: secret, for: device.id)
        let otherKey = SoftwareSigner().publicKey
        let wrong: [(String, Data)] = [
            ("key", proof(otherKey)),
            ("host id", proof(key, host: flipped(host.id.bytes))),
            ("device id", proof(key, device: flipped(device.id.bytes))),
            ("ids swapped", proof(key, host: device.id.bytes, device: host.id.bytes)),
            ("label", proof(key, label: "wiffletree-terminal-enroll-v2")),
            ("pairing's label", proof(key, label: "wiffletree-pair-v1")),
            ("no lengths", proof(key, lengths: false)),
            ("secret", proof(key, secret: flipped(secret))),
            ("proof", flipped(proof(key))),
            ("cut short", proof(key).prefix(31)),
            ("missing", Data())
        ]
        for (what, proof) in wrong {
            await #expect(throws: ConnectionError.commandFailed("That code no longer works. Show a new one on Studio Mac"), "\(what)") {
                try await send(key, proof, over: connection)
            }
        }
        #expect(await pendingKey == nil)
        // None of them spent the secret.
        guard case .waiting = try await send(key, proof(key), over: connection) else { throw TerminalError.notASetupCode }
    }

    // MARK: - Replays and other keys

    @Test func aReplayChangesNothing() async throws {
        let connection = await connect()
        defer { connection.close() }
        let code = await host.openSetup(secret: secret, for: device.id)
        #expect(try await terminals.enroll(scanned: code, publicKey: key) == .waiting)
        // Sent again, as after a lost answer.
        #expect(try await terminals.enroll(scanned: code, publicKey: key) == .waiting)
        #expect(await pendingKey == key)
        #expect(await host.terminals.setup?.otherKeyOffered == false)

        // The old proof carries no other key, from here or from another device.
        let refusal = ConnectionError.commandFailed("That code no longer works. Show a new one on Studio Mac")
        await #expect(throws: refusal) { try await send(SoftwareSigner().publicKey, proof(key), over: connection) }
        let other = await connect(as: DeviceKey(), terminals: TerminalAccess())
        defer { other.close() }
        await #expect(throws: refusal) { try await send(key, proof(key), over: other) }

        await host.allowPendingKey()
        #expect(try await terminals.enroll(scanned: code, publicKey: key) == refused)
    }

    @Test func anotherKeyWithARightProofIsAlreadyUsed() async throws {
        let connection = await connect()
        defer { connection.close() }
        let code = await host.openSetup(secret: secret, for: device.id)
        // Someone else scanned it first.
        let thief = SoftwareSigner().publicKey
        _ = try await send(thief, proof(thief), over: connection)
        #expect(try await terminals.enroll(scanned: code, publicKey: key) == .alreadyUsed)
        #expect(await pendingKey == thief)
        #expect(await host.terminals.setup?.otherKeyOffered == true)
    }

    @Test func anAnswerThatSaysBothIsAlreadyUsedAndAnUnknownOneIsAnError() throws {
        func reply(_ json: String) throws -> TerminalEnrollCommand.Reply {
            try HostJSON.decoder.decode(TerminalEnrollCommand.Reply.self, from: Data(json.utf8))
        }
        guard case .alreadyUsed = try reply(#"{"waiting":{},"already_used":{}}"#), case .waiting = try reply(#"{"waiting":{},"later":1}"#) else {
            throw TerminalError.notASetupCode
        }
        #expect(throws: DecodingError.self) { try reply(#"{"allowed":{}}"#) }
        #expect(throws: DecodingError.self) { try reply("{}") }
    }

    // MARK: - Codes that no longer work

    @Test func anExpiredSecretIsRefused() async throws {
        let connection = await connect()
        defer { connection.close() }
        let code = await host.openSetup(secret: secret, for: device.id)
        await host.setTerminals { $0.now += .seconds(120) }
        #expect(try await terminals.enroll(scanned: code, publicKey: key) == refused)
        #expect(await pendingKey == nil)
    }

    @Test func aSecretIsGoodUntilItsTwoMinutesAreUp() async throws {
        let connection = await connect()
        defer { connection.close() }
        let code = await host.openSetup(secret: secret, for: device.id)
        await host.setTerminals { $0.now += .seconds(119) }
        #expect(try await terminals.enroll(scanned: code, publicKey: key) == .waiting)
        // Spent in time, it still tells a resend from a wrong proof until it is answered.
        await host.setTerminals { $0.now += .seconds(300) }
        #expect(try await terminals.enroll(scanned: code, publicKey: key) == .waiting)
        await host.setTerminals { $0.now += .seconds(300) }
        #expect(try await terminals.enroll(scanned: code, publicKey: key) == refused)
    }

    @Test func aVoidedSecretIsRefusedAndItsRequestForgotten() async throws {
        let connection = await connect()
        defer { connection.close() }
        let first = await host.openSetup(secret: secret, for: device.id)
        #expect(try await terminals.enroll(scanned: first, publicKey: key) == .waiting)
        let second = await host.openSetup(secret: flipped(secret), for: device.id)
        #expect(await pendingKey == nil)
        #expect(try await terminals.enroll(scanned: first, publicKey: key) == refused)
        #expect(try await terminals.enroll(scanned: second, publicKey: key) == .waiting)
        // Closing the code does the same.
        await host.setTerminals { $0.setup = nil }
        #expect(try await terminals.enroll(scanned: second, publicKey: key) == refused)
    }

    // MARK: - What was scanned

    @Test func nothingIsSentBeforeTheIDsMatch() async throws {
        let connection = await connect()
        defer { connection.close() }
        _ = try await connection.request(PingCommand())
        let other = DeviceKey().id
        func code(host: KeyID, device: KeyID) -> String {
            FakeHost.line(["terminal_secret": secret.base64EncodedString(), "host_id": host.hex, "device_id": device.hex])
        }
        await #expect(throws: TerminalError.setupCodeForAnotherHost) {
            try await terminals.enroll(scanned: code(host: other, device: device.id), publicKey: key)
        }
        await #expect(throws: TerminalError.setupCodeForAnotherDevice) {
            try await terminals.enroll(scanned: code(host: host.id, device: other), publicKey: key)
        }
        await #expect(throws: TerminalError.setupCodeForAnotherHost) {
            try await terminals.enroll(scanned: code(host: device.id, device: host.id), publicKey: key)
        }
        #expect(await host.commands == ["subscribe", "ping"])
    }

    @Test func whatIsNotASetupCodeIsRefusedAndNothingSent() async throws {
        let connection = await connect()
        defer { connection.close() }
        _ = try await connection.request(PingCommand())
        let good = ["terminal_secret": secret.base64EncodedString(), "host_id": host.id.hex, "device_id": device.id.hex]
        var bad = ["", "not json", "https://example.com", "[]", "{}", secret.base64EncodedString()]
        for field in good.keys {
            bad.append(FakeHost.line(good.filter { $0.key != field }))
            for value in ["", "zz", "AQID", String(good[field]!.dropLast()), good[field]! + "00"] {
                bad.append(FakeHost.line(good.merging([field: value]) { $1 }))
            }
            bad.append(FakeHost.line((good as [String: Any]).merging([field: 1]) { $1 }))
        }
        // Pairing's code carries another secret, for another purpose.
        bad.append(FakeHost.line(["secret": good["terminal_secret"]!, "host_id": host.id.hex, "device_id": device.id.hex]))
        for text in bad {
            await #expect(throws: TerminalError.notASetupCode, "\(text.count) characters") {
                try await terminals.enroll(scanned: text, publicKey: key)
            }
        }
        #expect(await host.commands == ["subscribe", "ping"])
    }

    // MARK: - The secret

    @Test func theSecretIsNeverSentStoredOrPrinted() async throws {
        let connection = await connect()
        defer { connection.close() }
        let text = String(decoding: secret, as: UTF8.self)
        let scanned = await host.openSetup(secret: secret, for: device.id)
        let code = try TerminalSetupCode(scanned: scanned)
        let taken = try await terminals.enroll(scanned: scanned, publicKey: key)
        await host.setTerminals { $0.setup = nil }
        let refused = try await terminals.enroll(scanned: scanned, publicKey: key)

        let enrolments = await host.terminals.enrolments
        #expect(enrolments.count == 2)
        for sent in enrolments {
            #expect(Set(sent.keys) == ["type", "public_key", "proof"])
            expectNothing(of: text, in: sent)
        }
        let proof = TerminalBytes(code.proof(publicKey: key))
        for value in [code, taken, refused, TerminalEnrollCommand(publicKey: TerminalBytes(key), proof: proof), terminals, connection] as [Any] {
            expectNothing(of: text, in: value)
        }
        for error in [TerminalError.notASetupCode, .setupCodeForAnotherHost, .setupCodeForAnotherDevice] {
            expectNothing(of: text, in: error)
            expectNothing(of: text, in: error.localizedDescription)
        }
        // Even from a code that holds it but is refused.
        do {
            _ = try TerminalSetupCode(scanned: FakeHost.line(["terminal_secret": secret.base64EncodedString(), "host_id": "x", "device_id": "y"]))
            Issue.record("It was not refused")
        } catch {
            expectNothing(of: text, in: error)
            expectNothing(of: text, in: error.localizedDescription)
        }
        let stored = try JSONEncoder().encode(store.hosts())
        expectNothing(of: text, in: String(decoding: stored, as: UTF8.self))
        expectNothing(of: text, in: UserDefaults.standard.dictionaryRepresentation())
    }

    @Test func theDemoRefusesSetup() async throws {
        let code = await host.openSetup(secret: secret, for: device.id)
        await #expect(throws: DemoHostConnection.notAvailable) { try await TerminalAccess.demo().enroll(scanned: code, publicKey: key) }
    }
}
