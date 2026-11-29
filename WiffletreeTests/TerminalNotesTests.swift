import Foundation
import Testing
@testable import Wiffletree
import WiffletreeKit

/// The Inbox's notes about terminals, in the Mac's words.
@MainActor
struct TerminalNotesTests {
    private func snapshot(_ notes: String) throws -> Snapshot {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let json = """
            {"projects": [{"id": "p", "name": "Open"}],
             "sessions": [{"id": "s", "project_id": "p", "name": "Open", "role": "project_orchestrator", "provider": "claude", "status": "ready"}],
             "attention": [{"id": "a", "project_id": "p", "session_id": "s", "operation_id": "question:1", "prompt": "Which?"}],
             "workspace_notes": [\(notes)]}
            """
        return try decoder.decode(Snapshot.self, from: Data(json.utf8))
    }

    private func words(_ kind: String, network: String? = nil, more: Int? = nil) throws -> TerminalNoteWords {
        let note = """
            {"note": "terminal", "id": "n", "device_name": "iPhone\\n\\u202e", "short_id": "e4519b07", "at": 1, "kind": "\(kind)",
             "turned_off_by": "Mac\\u2066Book", "by_short_id": "81c3f09a",
             "network": \(network.map { "\"\($0)\"" } ?? "null"), "more": \(more.map(String.init) ?? "null")}
            """
        return TerminalNoteWords(try #require(snapshot(note).terminalNotes.first), hostName: "Studio Mac")
    }

    @Test func eachKindSaysWhatTheMacSays() throws {
        let opened = try words("opened")
        #expect(opened.title?.hasPrefix("Terminal opened from iPhone (e4519b07) at ") == true)
        #expect(opened.detail == "Not you? Turn it off here, then remove the device on Studio Mac.")
        #expect(try words("turned_off").title == "MacBook (81c3f09a) turned off Terminal for iPhone (e4519b07)")
        let allowed = try words("key_allowed")
        #expect(allowed.title == "Terminal was allowed on iPhone (e4519b07)" && allowed.detail == "It was allowed on Studio Mac.")
        #expect(try words("network_added", network: "10.0.0.0/24").title == "Terminal was allowed from the network 10.0.0.0/24")
        for kind in ["opened", "turned_off", "key_allowed", "network_added"] { #expect(try !words(kind, network: "x").isRed) }
    }

    @Test func whatTheMacDidNotAllowOrCouldNotSaveIsRed() throws {
        let key = try words("not_allowed")
        #expect(key.title == "Something put a Terminal key for iPhone (e4519b07) in Wiffletree’s store")
        #expect(key.detail == "It is not allowed on Studio Mac and does nothing. Look at Remote access there.")
        #expect(try words("not_allowed", network: "10.0.0.0/8\\n\\u202efine").title == "Something put the network 10.0.0.0/8 fine in Wiffletree’s store")
        #expect(try words("not_allowed", more: 12).title == "Something put 12 more keys and networks in Wiffletree’s store")
        #expect(try words("not_allowed", more: 1).title == "Something put 1 more key or network in Wiffletree’s store")
        let taken = try words("not_saved")
        #expect(taken.title == "Taking Terminal away from iPhone (e4519b07) was not saved.")
        #expect(taken.detail == "If it is still allowed, take it away again.")
        let removed = try words("not_saved", network: "10.0.0.0/8")
        #expect(removed.title == "Removing the network 10.0.0.0/8 was not saved.")
        #expect(removed.detail == "If it is still listed, remove it again.")
        #expect(try words("not_recorded", more: 1).title == "1 record about Terminal could not be written")
        #expect(try words("not_recorded", more: 3).title == "3 records about Terminal could not be written")
        for kind in ["not_allowed", "not_saved", "not_recorded"] { #expect(try words(kind).isRed) }
    }

    /// Never an open, nor anything else that may not have happened.
    @Test(arguments: ["", "kind_of_a_later_version", "stopped", "Opened"])
    func aKindItDoesNotKnowSaysNothing(_ kind: String) throws {
        let words = try words(kind)
        #expect(words.title == nil && words.detail == nil && !words.isRed)
    }

    @Test func theBadgeCountsEachNoteAndItemOnce() async throws {
        let notes = #"{"note": "terminal", "id": "n1", "device_name": "x", "at": 1, "kind": "opened"}, {"note": "terminal", "id": "n2", "device_name": "x", "at": 1}, {"note": "device_paired", "device_id": "x"}"#
        let connection = FakeConnection(snapshot: try snapshot(notes))
        let host = LiveHost(id: .paired(DeviceKey().id), paired: .fake("Studio Mac"), lastSeen: nil, connect: { connection })
        connection.yield(.connected(address: HostAddress(host: "192.168.1.20"), level: .control))
        for _ in 0..<200 where host.snapshot == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(host.openAttentionCount == 1 && host.inboxCount == 3)
        // The host's own count is of the same things, and adds none.
        connection.yield(.attention(count: 3))
        try await Task.sleep(for: .milliseconds(50))
        #expect(host.inboxCount == 3)
        let model = InboxModel(host: host)
        #expect(model.open.count + model.terminalNotes.count == host.inboxCount)
    }
}
