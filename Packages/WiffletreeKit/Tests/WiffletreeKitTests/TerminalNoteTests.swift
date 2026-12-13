import Foundation
import Testing
@testable import WiffletreeKit

/// The Inbox's notes about terminals, which the host sends only to a client that lists `terminal`.
struct TerminalNoteTests {
    private func snapshot(notes: String?) throws -> Snapshot {
        let field = notes.map { #", "workspace_notes": \#($0)"# } ?? ""
        let json = #"{"projects": [{"id": "p", "name": "Open"}], "sessions": [], "attention": []\#(field)}"#
        return try HostJSON.decoder.decode(Snapshot.self, from: Data(json.utf8))
    }

    @Test func theHelloListsTerminal() throws {
        let hello = try HostJSON.encoder.encode(HelloLine(appVersion: "1.0"))
        let json = try #require(JSONSerialization.jsonObject(with: hello) as? [String: [String: Any]])
        #expect(json["hello"]?["capabilities"] as? [String] == ["terminal", "councils"])
    }

    @Test func aTerminalNoteIsRead() throws {
        let notes = try snapshot(notes: """
            [{"note": "terminal", "id": "n1", "device_name": "Michael's iPhone", "at": 1795000000000, "turned_off_by": null, "later": 1},
             {"note": "terminal", "id": "n2", "device_name": "Lost iPhone", "at": 1795000000001, "turned_off_by": "iPad"}]
            """).workspaceNotes
        #expect(notes == [
            .terminal(TerminalNote(id: "n1", deviceName: "Michael's iPhone", at: 1_795_000_000_000, turnedOffBy: nil)),
            .terminal(TerminalNote(id: "n2", deviceName: "Lost iPhone", at: 1_795_000_000_001, turnedOffBy: "iPad"))
        ])
    }

    @Test(arguments: [
        ("\"opened\"", TerminalNote.Kind.opened), ("\"turned_off\"", .turnedOff), ("\"key_allowed\"", .keyAllowed),
        ("\"network_added\"", .networkAdded), ("\"not_allowed\"", .notAllowed), ("\"not_saved\"", .notSaved),
        ("\"not_recorded\"", .notRecorded),
        ("\"from_the_future\"", .unknown), ("\"\"", .unknown), ("null", .unknown), ("7", .unknown), ("{}", .unknown)
    ])
    func aTerminalNotesKindIsWhatTheHostSaysOrUnknown(_ kind: String, _ read: TerminalNote.Kind) throws {
        let notes = try snapshot(notes: #"[{"note": "terminal", "id": "n", "device_name": "x", "at": 1, "kind": \#(kind)}]"#).workspaceNotes
        #expect(notes == [.terminal(TerminalNote(id: "n", deviceName: "x", at: 1, turnedOffBy: nil, kind: read))])
    }

    /// Never an open, which an allowed key or an added network would then read as.
    @Test func aNoteThatDoesNotSayItsKindIsUnknown() throws {
        let notes = try snapshot(notes: #"[{"note": "terminal", "id": "n", "device_name": "x", "at": 1, "change": "allowed"}]"#).workspaceNotes
        #expect(notes == [.terminal(TerminalNote(id: "n", deviceName: "x", at: 1, turnedOffBy: nil, kind: .unknown))])
    }

    @Test(arguments: [Int64.min, -1, 1 << 53, .max])
    func aNotesTimeStaysWhereADateCanBe(_ at: Int64) throws {
        let notes = try snapshot(notes: #"[{"note": "terminal", "id": "n", "device_name": "x", "at": \#(at)}]"#).workspaceNotes
        let clamped: Int64 = at < 0 ? 0 : (1 << 53) - 1
        #expect(notes == [.terminal(TerminalNote(id: "n", deviceName: "x", at: clamped, turnedOffBy: nil))])
    }

    @Test func notesAndWhatTheyHoldAreLimited() throws {
        let long = String(repeating: "n", count: 10_000)
        let one = #"{"note": "terminal", "id": "\#(long)", "device_name": "\#(long)", "at": 1, "turned_off_by": "\#(long)"}"#
        let unknown = #"{"note": "\#(long)"}"#
        let notes = try snapshot(notes: "[" + Array(repeating: "\(one),\(unknown)", count: 500).joined(separator: ",") + "]").workspaceNotes
        #expect(notes.count == 2 * WorkspaceNote.limit)
        for note in notes {
            switch note {
            case .terminal(let note): #expect(note.id.count == 256 && note.deviceName.count == 256 && note.turnedOffBy?.count == 256)
            case .control: Issue.record("No note here is about Face ID")
            case .unknown(let kind): #expect(kind.count == 256)
            }
        }
    }

    @Test func terminalNotesAreReadHoweverManyOthersComeFirst() throws {
        let others = Array(repeating: #"{"note": "device_paired"}"#, count: 100)
        let terminals = (0..<101).map { #"{"note": "terminal", "id": "n\#($0)", "device_name": "x", "at": 1}"# }
        let notes = try snapshot(notes: "[" + (others + terminals).joined(separator: ",") + "]").workspaceNotes
        let ids = notes.compactMap { if case .terminal(let note) = $0 { note.id } else { nil } }
        #expect(ids == (0..<100).map { "n\($0)" })
    }

    /// One bad note must not cost the person the whole workspace, nor the note after it.
    @Test(arguments: [
        #"{"note": "device_paired", "device_id": "x"}"#, #"{"note": "from_the_future", "deep": [{}]}"#, #"{"note": 7}"#, #"{"note": null}"#,
        #"{"note": "device_paired", "id": "n", "device_name": "x", "at": 1}"#, #"{"id": "n", "device_name": "x", "at": 1}"#,
        "{}", "[]", "null", "7", "\"terminal\"",
        #"{"note": "terminal"}"#, #"{"note": "terminal", "id": 7, "device_name": "x", "at": 1}"#,
        #"{"note": "terminal", "id": "n", "device_name": null, "at": 1}"#, #"{"note": "terminal", "id": "n", "device_name": "x", "at": 1e300}"#,
        #"{"note": "terminal", "id": "n", "device_name": "x", "at": 1, "turned_off_by": {}}"#
    ])
    func aNoteItDoesNotKnowIsUnknownAndTheOthersAreRead(_ odd: String) throws {
        let good = #"{"note": "terminal", "id": "n", "device_name": "iPhone", "at": 1}"#
        let notes = try snapshot(notes: "[\(good), \(odd), \(good)]").workspaceNotes
        #expect(notes.count == 3)
        let read = WorkspaceNote.terminal(TerminalNote(id: "n", deviceName: "iPhone", at: 1, turnedOffBy: nil))
        #expect(notes.first == read && notes.last == read)
        guard case .unknown = notes[1] else {
            Issue.record("Expected an unknown note, not \(notes[1])")
            return
        }
    }

    @Test(arguments: [nil, "null", "7", "{}", "\"x\"", "[]"])
    func aSnapshotWithNoNotesOrOddOnesIsRead(_ notes: String?) throws {
        let snapshot = try snapshot(notes: notes)
        #expect(snapshot.workspaceNotes.isEmpty && snapshot.projects.count == 1)
    }

    @Test func notesOutliveTheClosedProjects() throws {
        let snapshot = try snapshot(notes: #"[{"note": "terminal", "id": "n", "device_name": "iPhone", "at": 1}]"#)
        #expect(snapshot.withoutClosedProjects().workspaceNotes.count == 1)
    }

    @Test func theTerminalEventIsKnownAndOneFromTheFutureTolerated() throws {
        func kind(_ kind: String) throws -> HostEvent.Kind? {
            let json = #"{"event": {"cursor": {"epoch": "e", "seq": 1}, "kind": "\#(kind)", "later": [{}]}}"#
            return try HostJSON.decoder.decode(InboundFrame.self, from: Data(json.utf8)).event?.kind
        }
        #expect(try kind("terminal") == .terminal(noted: []))
        #expect(try kind("from_the_future") == .unknown("from_the_future"))
    }

    @Test(arguments: [
        (#"["opened", "kind_of_a_later_version"]"#, [TerminalNote.Kind.opened, .unknown]), (#"["not_saved"]"#, [.notSaved]),
        ("[]", []), ("null", []), ("7", []), ("[7]", [])
    ])
    func theTerminalEventSaysWhichNotesWereRaised(_ noted: String, _ kinds: [TerminalNote.Kind]) throws {
        let json = #"{"event": {"cursor": {"epoch": "e", "seq": 1}, "kind": "terminal", "noted": \#(noted)}}"#
        #expect(try HostJSON.decoder.decode(InboundFrame.self, from: Data(json.utf8)).event?.kind == .terminal(noted: kinds))
    }

    @Test func aNotesDeviceNetworkAndCountAreRead() throws {
        let notes = try snapshot(notes: """
            [{"note": "terminal", "id": "n1", "device_name": "Lost iPhone", "short_id": "3f2a91c0", "at": 1, "kind": "turned_off",
              "network": null, "more": null, "turned_off_by": "iPad", "by_short_id": "77d2a41e"},
             {"note": "terminal", "id": "n2", "device_name": "", "short_id": "", "at": 1, "kind": "network_added", "network": "192.168.2.0/24"},
             {"note": "terminal", "id": "n3", "device_name": "", "short_id": "", "at": 1, "kind": "not_allowed", "more": 12}]
            """).workspaceNotes
        #expect(notes == [
            .terminal(TerminalNote(
                id: "n1", deviceName: "Lost iPhone", at: 1, turnedOffBy: "iPad", kind: .turnedOff, shortID: "3f2a91c0", byShortID: "77d2a41e")),
            .terminal(TerminalNote(id: "n2", deviceName: "", at: 1, turnedOffBy: nil, kind: .networkAdded, network: "192.168.2.0/24")),
            .terminal(TerminalNote(id: "n3", deviceName: "", at: 1, turnedOffBy: nil, kind: .notAllowed, more: 12))
        ])
    }
}

/// Nothing typed, shown or secret is in anything these print of themselves.
@Suite(.timeLimit(.minutes(1)))
struct TerminalSecrecyTests {
    private let secret = "hunter2hunter2hu"
    private var bytes: TerminalBytes { TerminalBytes(Data(secret.utf8)) }

    @Test func valuesPrintNothingTheyHold() throws {
        var queue = TerminalInputQueue()
        try queue.append(bytes.data)
        queue.appendAnswer(bytes.data)
        let code = try TerminalSetupCode(scanned: """
            {"terminal_secret": "\(bytes.data.base64EncodedString())", "host_id": "\(DeviceKey().id.hex)", "device_id": "\(DeviceKey().id.hex)"}
            """)
        let output = TerminalOutput(offset: 0, bytes: bytes, isReplay: true)
        let events = TerminalEvents()
        events.yield(.output(output))
        let values: [Any] = [
            queue, code, output, events, events.makeAsyncIterator(),
            TerminalOutputMessage(terminalID: "t", offset: 0, bytes: bytes),
            InboundFrame(id: nil, error: nil, event: nil, terminalOutput: .init(terminalID: "t", offset: 0, bytes: bytes), terminalClosed: nil),
            TerminalMessage.output(.init(terminalID: "t", offset: 0, bytes: bytes)),
            TerminalInbox.Item.message(.output(.init(terminalID: "t", offset: 0, bytes: bytes))),
            TerminalEnrollCommand(publicKey: bytes, proof: bytes),
            RequestLine(version: 2, id: "1", command: TerminalInputCommand(terminalID: "t", seq: 1, bytes: bytes)),
            TerminalAttachCommand.Proof.signature(bytes, nonce: bytes)
        ]
        for value in values { expectNothing(of: secret, in: value) }
    }

    @Test func theAccessAndTheSessionPrintNothingTheyHold() async throws {
        let rig = TerminalRig()
        let (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await rig.host.setTerminals { $0.inputFaults = [.hold] }
        try await session.send(bytes.data)
        await rig.host.printed(bytes.data, in: session.id)
        try await rig.eventually { await session.heldUndrawn == secret.utf8.count }
        let token = await rig.host.terminals.sessions[session.id]!.token
        for value in [session, events, rig.terminals, session.events] as [Any] {
            expectNothing(of: secret, in: value)
            expectNoBytes(token, in: value)
        }
    }

    @Test func noErrorCarriesWhatTheHostSent() {
        let texts = [
            #"{"attached":{"from":0,"to":0,"next_input":"\#(secret)","resume_token":"\#(secret)"}}"#,
            #"{"terminal_output":{"terminal_id":"t","offset":0,"bytes":"\#(secret)!"}}"#, #"{"nonce":"\#(secret)!"}"#
        ]
        for text in texts {
            for error in [failure(InboundFrame.self, text), failure(TerminalNonceCommand.Reply.self, text), failure(TerminalAttachCommand.Reply.self, text)] {
                guard let error else { continue }
                #expect(!error.localizedDescription.contains(secret))
                #expect(!"\(error)".contains(secret))
            }
        }
        for error in [TerminalError.faceIDNeeded, .networkNotAllowed, .inputFull, .notAttached, .notASetupCode] {
            #expect(!error.localizedDescription.isEmpty)
        }
    }

    private func failure<T: Decodable>(_ type: T.Type, _ json: String) -> (any Error)? {
        do {
            _ = try HostJSON.decoder.decode(type, from: Data(json.utf8))
            return nil
        } catch {
            return error
        }
    }

    private func expectNoBytes(_ data: Data, in value: Any) {
        var dumped = ""
        dump(value, to: &dumped)
        for printed in ["\(value)", String(reflecting: value), dumped] {
            #expect(!printed.contains(data.base64EncodedString()) && !printed.contains(data.hex))
        }
    }
}
