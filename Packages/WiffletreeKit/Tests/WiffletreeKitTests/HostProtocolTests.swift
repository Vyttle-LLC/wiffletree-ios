import Foundation
import Testing
@testable import WiffletreeKit

struct FramingTests {
    private func json(_ value: some Encodable) throws -> NSDictionary {
        try JSONSerialization.jsonObject(with: HostJSON.encoder.encode(value)) as! NSDictionary
    }

    @Test func aRequestCarriesItsCommandsFieldsBesideItsType() throws {
        let line = RequestLine(version: 2, id: "r1", command: MessagesCommand(sessionID: "c1", limit: 20))
        #expect(try json(line) == [
            "version": 2, "id": "r1",
            "command": ["type": "messages", "session_id": "c1", "limit": 20]
        ] as NSDictionary)
        #expect(try json(RequestLine(version: 2, id: "r2", command: SnapshotCommand())) == [
            "version": 2, "id": "r2", "command": ["type": "snapshot"]
        ] as NSDictionary)
    }

    @Test func helloNamesTheProtocolAndNoCredential() throws {
        let hello = try json(HelloLine(appVersion: "1.0"))["hello"] as! NSDictionary
        #expect(hello["protocols"] as? [Int] == [2, 2])
        #expect(hello["app_version"] as? String == "1.0")
        #expect(hello["credential"] == nil)
    }

    @Test func eventsDecodeTheirKindAndTolerateNewOnes() throws {
        func event(_ text: String) throws -> HostEvent {
            try HostJSON.decoder.decode(InboundFrame.self, from: Data(text.utf8)).event!
        }
        #expect(try event(#"{"event":{"cursor":{"epoch":"e","seq":42},"kind":"steps","sessions":["s1"]}}"#)
            == HostEvent(cursor: Cursor(epoch: "e", seq: 42), kind: .steps(sessions: ["s1"])))
        #expect(try event(#"{"event":{"cursor":{"epoch":"e","seq":43},"kind":"attention","count":2}}"#).kind == .attention(count: 2))
        #expect(try event(#"{"event":{"cursor":{"epoch":"e","seq":44},"kind":"weather","rain":true}}"#).kind == .unknown("weather"))
    }

    @Test func theChallengeVerdictIsAnObjectOrAWord() throws {
        let decode = { (text: String) in try JSONDecoder().decode(ChallengeVerdict.self, from: Data(text.utf8)) }
        #expect(try decode(#"{"accepted":{"level":"view_only"}}"#) == .accepted(.viewOnly))
        #expect(try decode(#""unpaired""#) == .unpaired)
    }

    @Test func aSnapshotToleratesFieldsAndStatesItDoesNotKnow() throws {
        let data = try JSONSerialization.data(withJSONObject: ["result": FakeHost.snapshot])
        let snapshot = try #require(try HostJSON.decoder.decode(ResultBox<Snapshot>.self, from: data).result)
        #expect(snapshot.projects.map(\.name) == ["iOS app"])
        #expect(snapshot.sessions.first?.role == .projectOrchestrator)
        #expect(snapshot.sessions.first?.projectID == "p1")
        #expect(snapshot.attention.first?.sessionID == "c1")
        #expect(snapshot.tickets.first?.coordinatorID == "c1")
        #expect(snapshot.attention.first?.options == ["Yes", "No"])
        #expect(snapshot.tickets.first?.state.rawValue == "a_state_from_the_future")
        #expect(snapshot.tickets.first?.pullRequest?.checks == .success)
        #expect(snapshot.tickets.first?.verification == nil)
        #expect(snapshot.tickets.first?.ledger.isEmpty == true)
    }

    /// What a host sends a client that lists `councils`: council members, a Council row and the method skills.
    @Test func aSnapshotWithCouncilsDecodes() throws {
        var snapshot = FakeHost.snapshot
        snapshot["sessions"] = [
            [
                "id": "c1", "project_id": "p1", "parent_id": NSNull(), "repository_id": NSNull(), "name": "Coordinator",
                "role": "project_orchestrator", "provider": "claude", "status": "working", "archived": false
            ],
            [
                "id": "m1", "project_id": "p1", "parent_id": "c1", "repository_id": "r1", "name": "Council member",
                "role": "council_member", "provider": "codex", "status": "working", "archived": false,
                "focus": "council 1 · member 2"
            ],
        ]
        snapshot["attention"] = [[
            "id": "a2", "project_id": "p1", "session_id": "m1", "host": "local", "operation_id": "question:2",
            "prompt": "Which commit?", "options": ["A", "B"], "answer": NSNull()
        ]]
        snapshot["jobs"] = [["id": "j1", "kind": "council", "name": "Council", "enabled": true]]
        snapshot["skills"] = ["standard", "bake-off", "hill-climb"].map { ["name": $0, "kind": "method", "warnings": []] }
        snapshot["councils"] = [["name": "bake-off", "warnings": []]]
        let data = try JSONSerialization.data(withJSONObject: ["result": snapshot])
        let decoded = try #require(try HostJSON.controlDecoder.decode(ResultBox<Snapshot>.self, from: data).result)
        let roles: [Session.Role] = decoded.sessions.map(\.role)
        #expect(roles == [.projectOrchestrator, .councilMember])
        #expect(decoded.attention.first?.sessionID == "m1")
    }

    @Test func helloListsTerminalsFaceIDAndCouncils() throws {
        let hello = try json(HelloLine(appVersion: "1", listsControl: true))["hello"] as? [String: Any]
        #expect(hello?["capabilities"] as? [String] == ["terminal", "control-check", "councils"])
        let older = try json(HelloLine(appVersion: "1"))["hello"] as? [String: Any]
        #expect(older?["capabilities"] as? [String] == ["terminal", "councils"])
    }

    @Test func aTicketCarriesItsReviewCyclesAndFindings() throws {
        let text = #"""
        {"id":"t1","coordinator_id":"c1","title":"Alert","brief":"…","worktree":"/w","branch":"b","state":"verifying",
         "verification":{"cycle":2,"level":{"name":"Full","kind":"full_review"},"max_rounds":3,"outcome":"running",
          "rounds":[{"round":1,"commit":"8be41a9","verifiers":[{"session_id":"v1","role":"reviewer","focus":"Correctness",
           "message_id":"m1","result":"failed","report_id":"m2"}]}],"small":false},
         "previous_cycles":[{"cycle":1,"max_rounds":3,"outcome":"blocked","rounds":[]}],
         "ledger":[{"id":"F1","severity":"blocking","location":"src/alert.rs:88","summary":"Fires twice","trigger":"two thresholds",
          "evidence":"…","focus":"Correctness","cycle":2,"round":1,"status":"open"}]}
        """#
        let ticket = try HostJSON.decoder.decode(Ticket.self, from: Data(text.utf8))
        let round = try #require(ticket.verification?.rounds.first)
        #expect(ticket.verification?.level?.kind == .fullReview)
        #expect(ticket.verification?.outcome == .running)
        #expect(round.verifiers.first?.result == .failed)
        #expect(ticket.previousCycles.first?.level == nil)
        #expect(ticket.ledger.first?.severity == .blocking)
        #expect(ticket.ledger.first?.status == .open)
    }
}
