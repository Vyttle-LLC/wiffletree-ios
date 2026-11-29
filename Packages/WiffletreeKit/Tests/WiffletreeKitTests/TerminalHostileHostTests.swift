import Foundation
import Testing
@testable import WiffletreeKit

/// A host that is broken or means harm can end the terminal, and nothing more.
@Suite(.timeLimit(.minutes(1)))
struct TerminalHostileHostTests {
    private let rig = TerminalRig()
    private var host: FakeHost { rig.host }
    private static let token = Data(count: 32).base64EncodedString()
    private static let tooLarge = "9007199254740992"
    private static let largest = "9007199254740991"

    private func output(_ id: String, _ offset: String, _ bytes: Data) -> String {
        #"{"terminal_output":{"terminal_id":"\#(id)","offset":\#(offset),"bytes":"\#(bytes.base64EncodedString())"}}"#
    }

    private func shown(_ offset: UInt64, _ text: String) -> TerminalSession.Event {
        .output(TerminalOutput(offset: offset, bytes: TerminalBytes(Data(text.utf8))))
    }

    private func read<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try HostJSON.decoder.decode(type, from: Data(json.utf8))
    }

    // MARK: - Output

    /// An offset and a number of bytes. Typed, for the compiler to take it in time.
    private static let beyondTheContract: [(String, Int)] = [
        (tooLarge, 1), (largest, 2), ("18446744073709551615", 1), ("-1", 1), ("1.5", 1), ("1e300", 1), ("0", 65_537), ("0", 4_194_304)
    ]

    @Test(arguments: beyondTheContract)
    func outputBeyondWhatTheContractAllowsChangesNothing(_ offset: String, _ count: Int) async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.sendRaw(output(session.id, offset, Data(count: count)), to: session.id)
        await host.printed(Data("ok".utf8), in: session.id)
        #expect(await events.next() == shown(0, "ok"))
    }

    @Test func theLargestPieceIsTaken() throws {
        let message = try read(InboundFrame.self, output("t", "0", Data(count: 64 * 1024))).terminalMessage
        guard case .output(let taken) = message else { throw ConnectionError.closed }
        #expect(taken.bytes.data.count == 64 * 1024)
    }

    @Test(arguments: ["another", "", "T"])
    func aPieceOrAnEndingOfAnotherSessionChangesNothing(_ other: String) async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.sendRaw(output(other, "0", Data("zzz".utf8)), to: session.id)
        await host.sendRaw(#"{"terminal_closed":{"terminal_id":"\#(other)","reason":"revoked","exit_status":null}}"#, to: session.id)
        await host.sendRaw(output(other, "4000", Data("zzz".utf8)), to: session.id)
        await host.printed(Data("ok".utf8), in: session.id)
        #expect(await events.next() == shown(0, "ok"))
        #expect(await session.heldUndrawn == 2)
        try await session.send(Data("x".utf8))
        try await rig.eventually { await rig.typed(session.id) == Data("x".utf8) }
        // Nothing of it counts as output of this one.
        await host.endTerminal(session.id, reason: "stopped")
        #expect(await events.next() == .ended(.closed(.stopped)))
    }

    // MARK: - What is held

    /// The window is the host's to keep. One that ignores it, or sends a byte at a time, is held to it here.
    @Test(arguments: [64 * 1024, 1])
    func aHostThatIgnoresTheWindowFillsNothing(piece: Int) async throws {
        let (session, _, connection) = try await rig.open()
        defer { connection.close() }
        let pieces = piece == 1 ? 20_000 : 100
        for index in 0..<pieces {
            await host.sendRaw(output(session.id, "\(index * piece)", Data(count: piece)), to: session.id)
        }
        _ = try await rig.terminals.status()
        #expect(await session.heldUndrawn <= 1024 * 1024 + 256 * 1024)
        #expect(await session.heldPieces <= 4096)
    }

    /// Paused on a link where the host still counts it attached, nothing reads what comes.
    @Test(arguments: [64 * 1024, 1, 0])
    func whatComesWhileNothingReadsIsBoundedAndItsEndingStillHeard(piece: Int) async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.setTerminals {
            $0.inputFaults = [.refuse("Not now")]
            $0.now += .seconds(301)
        }
        try await session.send(Data("x".utf8))
        await rig.through(.paused(.refused("Not now")), &events)
        rig.signer.cancel(true)
        await session.reattach()
        await rig.through(.paused(.faceIDNeeded), &events)

        let pieces = piece == 64 * 1024 ? 100 : 40_000
        for index in 0..<pieces {
            await host.sendRaw(output(session.id, "\(index * piece)", Data(count: piece)), to: session.id)
        }
        for _ in 0..<1000 {
            await host.sendRaw(#"{"terminal_closed":{"terminal_id":"\#(session.id)","reason":"exited","exit_status":3}}"#, to: session.id)
        }
        _ = try await rig.terminals.status()
        let inbox = try #require(await session.keptInbox)
        // The ending takes its 64 bytes whatever else waits.
        #expect(inbox.held.bytes <= 2_097_216)
        #expect(inbox.held.messages <= 32_769)

        await host.endTerminal(session.id, reason: "exited", exitStatus: 3)
        rig.signer.cancel(false)
        await session.reattach()
        let rest = await rig.through(.ended(.closed(.exited, exitStatus: 3)), &events)
        // What was passed over is still told as lost.
        if piece > 0 { #expect(rest.contains(.lost(UInt64(pieces * piece)))) }
    }

    @Test func anotherTerminalsFloodBeforeTheOpenIsAnsweredIsBounded() async throws {
        let connection = await rig.connect()
        defer { connection.close() }
        let link = try await connection.terminalLink()
        let inbox = await TerminalInbox(on: link, of: nil)
        for _ in 0..<200 {
            let message = try read(InboundFrame.self, output("other", "0", Data(count: 64 * 1024))).terminalMessage
            inbox.deliver(try #require(message))
        }
        #expect(inbox.held.bytes <= 2 * 1024 * 1024)
    }

    /// Room given back as it is read: a session that keeps up never loses any.
    @Test func aSessionThatKeepsUpLosesNothing() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        var last: UInt64 = 0
        for _ in 0..<60 {
            await host.printed(Data(count: 100_000), in: session.id)
            while last < UInt64(await host.terminals.sessions[session.id]!.printed.count), let event = await events.next() {
                guard case .output(let output) = event else {
                    Issue.record("\(event)")
                    return
                }
                #expect(output.offset == last)
                last = output.end
                await session.drew(upTo: last)
            }
        }
        #expect(last == 6_000_000)
    }

    // MARK: - Numbers

    @Test(arguments: [tooLarge, "18446744073709551615", "-1", "0.5"])
    func inputNumbersBeyondWhatTheContractAllowsAreRefused(_ number: String) {
        #expect(throws: (any Error).self) { try read(TerminalInputCommand.Reply.self, #"{"next_input":\#(number),"full":false}"#) }
        for field in ["from", "to", "next_input"] {
            let fields = ["from": "0", "to": "0", "next_input": "1"].merging([field: number]) { $1 }.map { "\"\($0)\":\($1)" }.joined(separator: ",")
            #expect(throws: (any Error).self) {
                try read(TerminalAttachCommand.Reply.self, #"{"attached":{\#(fields),"resume_token":"\#(Self.token)"}}"#)
            }
        }
    }

    /// It would skip numbers the host never saw, and leave it expecting none.
    @Test func aReplyThatSkipsInputNumbersIsRefused() throws {
        var queue = TerminalInputQueue()
        try queue.append(Data("a".utf8))
        let next = queue.next()
        let piece = try #require(next)
        #expect(throws: ConnectionError.self) { try queue.applied(piece, next: piece.seq + 2) }
        #expect(queue.next() == piece)
        try queue.applied(piece, next: piece.seq + 1)
        #expect(queue.isEmpty)
    }

    @Test func noNumberIsGivenAtTheLimit() throws {
        var queue = TerminalInputQueue()
        try queue.hostExpects((1 << 53) - 1)
        try queue.append(Data("a".utf8))
        #expect(queue.next()?.seq == (1 << 53) - 1)
        #expect(throws: ConnectionError.self) { try queue.hostExpects(1 << 53) }
    }

    /// A `from` before what was asked would set the acks back.
    @Test func anAttachAnsweredFromBeforeWhatWasDrawnIsRefused() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.printed(Data("seen".utf8), in: session.id)
        _ = await events.next()
        await session.drew(upTo: 4)
        await host.setTerminals { $0.attachFrom = 1 }
        await host.dropConnections()
        while let event = await events.next() {
            if case .paused(.refused) = event { return }
            #expect(event == .reattaching)
        }
    }

    @Test(arguments: [0, 1, 31, 33, 1000])
    func aNonceOrTokenThatIsNot32BytesIsRefused(_ count: Int) throws {
        let wrong = Data(count: count).base64EncodedString(), right = Data(count: 32).base64EncodedString()
        func attached(_ token: String) -> String { #"{"attached":{"from":0,"to":0,"next_input":1,"resume_token":"\#(token)"}}"# }
        func opened(_ token: String) -> String { #"{"opened":{"terminal_id":"t","resume_token":"\#(token)"}}"# }
        #expect(throws: (any Error).self) { try read(TerminalAttachCommand.Reply.self, attached(wrong)) }
        #expect(throws: (any Error).self) { try read(TerminalOpenCommand.Reply.self, opened(wrong)) }
        #expect(throws: (any Error).self) { try read(TerminalNonceCommand.Reply.self, #"{"nonce":"\#(wrong)"}"#) }
        _ = try read(TerminalAttachCommand.Reply.self, attached(right))
        _ = try read(TerminalOpenCommand.Reply.self, opened(right))
        _ = try read(TerminalNonceCommand.Reply.self, #"{"nonce":"\#(right)"}"#)
    }

    @Test func devicesAndWhatTheyHoldAreLimited() throws {
        let session = #"{"terminal_id":"t","opened_at":1,"attached":true,"ends_at":null}"#
        let sessions = Array(repeating: session, count: 1000).joined(separator: ",")
        let device = #"{"device_id":"\#(DeviceKey().id.hex)","name":"\#(String(repeating: "n", count: 10_000))","enabled":true,"sessions":[\#(sessions)]}"#
        let devices = try read(TerminalDevicesCommand.Reply.self, #"{"devices":[\#(Array(repeating: device, count: 300).joined(separator: ","))]}"#).devices
        #expect(devices.count == TerminalDevicesCommand.deviceLimit)
        #expect(devices.allSatisfy { $0.sessions.count == TerminalStatus.sessionLimit && $0.name.count == 256 })
    }

    @Test func aSessionWhoseIDIsTooLongIsNotRead() {
        let json = #"{"terminal_id":"\#(String(repeating: "t", count: 129))","opened_at":1,"attached":true,"ends_at":null}"#
        #expect(throws: (any Error).self) { try read(TerminalSummary.self, json) }
    }

    @Test func anIDThatIsTooLongIsRefused() {
        func opened(_ id: String) -> String { #"{"opened":{"terminal_id":"\#(id)","resume_token":"\#(Self.token)"}}"# }
        #expect(throws: (any Error).self) { try read(TerminalOpenCommand.Reply.self, opened(String(repeating: "t", count: 129))) }
        #expect(throws: Never.self) { try read(TerminalOpenCommand.Reply.self, opened(String(repeating: "t", count: 128))) }
    }

    // MARK: - Odd fields

    @Test(arguments: [
        #""reason":"exited","exit_status":1e300"#, #""reason":"exited","exit_status":"7""#, #""reason":"exited","exit_status":[]"#,
        #""reason":"exited""#, #""reason":7"#, #""reason":null"#, #""exit_status":1"#
    ])
    func anEndingWithOddFieldsStillEnds(_ fields: String) async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.sendRaw(#"{"terminal_closed":{"terminal_id":"\#(session.id)",\#(fields)}}"#, to: session.id)
        let expected: TerminalEndReason = fields.contains("exited") ? .exited : .unknown
        #expect(await events.next() == .ended(.closed(expected)))
    }

    @Test(arguments: ["closed", "stopped", "revoked", "away_too_long", "host_quit", "taken_over", "later"])
    func anExitStatusMeansNothingUnlessItExited(_ reason: String) throws {
        #expect(try read(TerminalEnd.self, #"{"reason":"\#(reason)","exit_status":9}"#).exitStatus == nil)
        #expect(try read(TerminalEnd.self, #"{"reason":"exited","exit_status":9}"#).exitStatus == 9)
    }

    /// Reads, or is refused; never a crash, and times stay where a date can be.
    @Test func aStatusWithOddFieldsNeverCrashes() {
        let odd = [
            "null", "true", "-1", "0", "1e300", "-1e300", "9223372036854775807", "-9223372036854775808", "18446744073709551615",
            "\"\"", "\"x\"", "[]", "{}", "[[]]", "[null]", "[{}]", "\"\\u0000\"", "\"\(String(repeating: "f", count: 64))\""
        ]
        let session = ["terminal_id": "\"t\"", "opened_at": "1", "attached": "true", "ends_at": "1"]
        let status = ["enabled": "true", "pending_key_id": "null", "key_id": "null", "network_allowed": "true", "sessions": "[]"]
        func json(_ fields: [String: String]) -> String { "{" + fields.map { "\"\($0)\":\($1)" }.joined(separator: ",") + "}" }
        var readable = 0
        for value in odd {
            for field in status.keys {
                if (try? read(TerminalStatus.self, json(status.merging([field: value]) { $1 }))) != nil { readable += 1 }
            }
            for field in session.keys {
                let sessions = "[" + json(session.merging([field: value]) { $1 }) + "]"
                guard let read = try? read(TerminalStatus.self, json(status.merging(["sessions": sessions]) { $1 })) else { continue }
                readable += 1
                for summary in read.sessions {
                    #expect((0..<1 << 53).contains(summary.openedAt) && (0..<1 << 53).contains(summary.endsAt ?? 0))
                }
            }
        }
        #expect(readable > 20)
    }

    @Test func aStatusHoldsOnlySoManySessions() throws {
        let one = #"{"terminal_id":"t","opened_at":1,"attached":true,"ends_at":null}"#
        let sessions = Array(repeating: one, count: 10_000).joined(separator: ",")
        let status = try read(TerminalStatus.self, #"{"enabled":true,"pending_key_id":null,"key_id":null,"network_allowed":true,"sessions":[\#(sessions)]}"#)
        #expect(status.sessions.count == TerminalStatus.sessionLimit)
    }
}
