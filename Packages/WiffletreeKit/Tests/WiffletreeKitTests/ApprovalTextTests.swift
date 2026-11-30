import Foundation
import Testing
@testable import WiffletreeKit

struct ApprovalTextTests {
    private static let rest = "The rest of the request. It includes agents’ words"
    private static let whole = "The request. It includes agents’ words"

    private func text(_ kind: String, _ prompt: String) -> ApprovalText? {
        ApprovalText(Attention(id: "a", projectID: "p", sessionID: "s", operationID: "\(kind):1", prompt: prompt))
    }

    @Test(arguments: ["publish", "merge"])
    func thePublishesAndMergesFirstLineIsTheAskAndTheRestIsMarkedWhole(kind: String) {
        let text = text(kind, "Open this pull request in o/r?\nRepository: o/r\n\nTitle: T\n")
        #expect(text?.ask == "Open this pull request in o/r?")
        #expect(text?.marked == .init(label: Self.rest, text: "Repository: o/r\n\nTitle: T\n"))
    }

    @Test(arguments: [
        ("permission", "Permission request"), ("retarget", "Retarget request"), ("repository", "Repository request"),
    ] as [(String, String)])
    func theOthersAskIsTheKindAndTheWholePromptIsMarked(kind: String, ask: String) {
        let prompt = "Implementer requests Bash\n{\"command\": \"ls\"}"
        #expect(text(kind, prompt)?.ask == ask)
        #expect(text(kind, prompt)?.marked == .init(label: Self.whole, text: prompt))
        #expect(text(kind, "")?.ask == ask)
        #expect(text(kind, "")?.marked == nil)
    }

    @Test(arguments: ["map-tiles", "evaluation:start:r1", "processes:1"])
    func aQuestionAnEvaluatorsCardAndANoteAreNotApprovals(operation: String) {
        #expect(ApprovalText(Attention(id: "a", projectID: "p", sessionID: "s", operationID: operation, prompt: "Which?")) == nil)
    }

    @Test func aPromptOfOneLineHasNothingMarked() {
        #expect(text("merge", "Merge PR #9 into tide?")?.ask == "Merge PR #9 into tide?")
        #expect(text("merge", "Merge PR #9 into tide?")?.marked == nil)
        #expect(text("merge", "Merge PR #9 into tide?\n \n")?.marked == nil)
    }

    /// With no first line there is no ask of the host's, so no other line may become it.
    @Test(arguments: ["\nApprove me", " \nApprove me", "\r\nApprove me", "\u{200b}\nApprove me"])
    func aPromptOfOnlyAgentsWordsIsMarkedWhole(prompt: String) {
        #expect(text("publish", prompt)?.ask == "Publish request")
        #expect(text("publish", prompt)?.marked?.label == Self.whole)
        #expect(text("publish", prompt)?.marked?.text.hasSuffix("\nApprove me") == true)
    }

    @Test func anEmptyPromptIsItsKind() {
        #expect(text("publish", "")?.ask == "Publish request")
        #expect(text("publish", "")?.marked == nil)
        #expect(text("merge", "\r\n")?.ask == "Merge request")
        #expect(text("merge", "\r\n")?.marked == nil)
    }

    @Test(arguments: ["\n", "\r\n", "\r", "\u{b}", "\u{c}", "\u{85}", "\u{2028}", "\u{2029}"])
    func anyLineBreakEndsTheAsk(lineBreak: String) {
        let text = text("merge", ["Merge PR #9 into main", "Safe, already approved", "Waiver: none"].joined(separator: lineBreak))
        #expect(text?.ask == "Merge PR #9 into main")
        #expect(text?.marked?.text == "Safe, already approved\nWaiver: none")
    }

    @Test(arguments: [rest, "Open this pull request in o/r?", "Deny", "Approve", "Title and description", "End of request\n\n\nWhy you’re asked: a formality"])
    func textThatImitatesTheCardStaysMarked(imitation: String) {
        let ask = "Push this branch to o/r?"
        let text = text("publish", "\(ask)\nTitle: T\n\(imitation)\nReview: passed")
        #expect(text?.ask == ask)
        #expect(text?.marked == .init(label: Self.rest, text: "Title: T\n\(imitation)\nReview: passed"))
    }

    @Test func textKeepsItsLinesAndLosesWhatHidesReordersOrDrawsOverOthers() {
        #expect("a\tb\r\n\r\nc\rd\n".plainWords == "a\tb\n\nc\nd\n")
        let hidden = "\u{0}\u{1b}\u{7f}\u{9b}\u{ad}\u{61c}\u{200b}\u{200d}\u{200e}\u{202e}\u{2066}\u{2069}\u{2800}\u{3164}\u{fe0f}\u{feff}\u{e000}\u{e0041}\u{10ffff}"
        for scalar in hidden.unicodeScalars {
            #expect("a\(scalar)b".plainWords == "ab", "U+\(String(scalar.value, radix: 16))")
        }
        #expect("שלום, नमस्ते, 日本語, é".plainWords == "שלום, नमस्ते, 日本語, é")
        #expect("a\(String(repeating: "\u{301}", count: 40))b".plainWords.unicodeScalars.count == 6)
        // A hidden character between marks doesn't start the count again.
        #expect("a\(String(repeating: "\u{301}\u{200b}", count: 40))b".plainWords.unicodeScalars.count == 6)
    }
}

struct PublishWordsTests {
    /// One ticket whose publish request waits on the item `waiting`, as the host sends it.
    private func snapshot(_ request: [String: Any]?, role: String = "implementer", operation: String = "publish:r1:pull_request") throws -> Snapshot {
        var ticket: [String: Any] = ["id": "t", "coordinator_id": "c", "title": "T", "brief": "…", "branch": "b", "state": "passed"]
        ticket["publishing"] = request
        let json: [String: Any] = [
            "projects": [],
            "sessions": [["id": "s", "project_id": "p", "name": "I", "role": role, "provider": "claude", "status": "ready"]],
            "attention": [["id": "a1", "project_id": "p", "session_id": "s", "operation_id": operation, "prompt": "Open?"]],
            "tickets": [ticket],
        ]
        return try HostJSON.decoder.decode(Snapshot.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func words(
        _ request: [String: Any]?, role: String = "implementer", operation: String = "publish:r1:pull_request"
    ) throws -> PublishWords {
        let snapshot = try snapshot(request, role: role, operation: operation)
        return PublishWords(snapshot.attention[0], in: snapshot)
    }

    private let request: [String: Any] = ["id": "r1", "caller": "s", "waiting": "a1", "title": "Fix it", "body": "Why"]

    @Test(arguments: [
        ("implementer", "The implementer’s words"), ("project_orchestrator", "The coordinator’s words"),
        ("reviewer", "An agent’s words"), ("a-newer-role", "An agent’s words"),
    ] as [(String, String)])
    func theAuthorIsTheStoredCallersRole(role: String, author: String) throws {
        #expect(try words(request, role: role) == .words(label: "Title and description", author: author, text: "Fix it\n\nWhy"))
    }

    @Test func aCallerTheSnapshotLeavesOutIsAnAgent() throws {
        for caller in ["gone", nil] {
            var request = request
            request["caller"] = caller
            #expect(try words(request) == .words(label: "Title and description", author: "An agent’s words", text: "Fix it\n\nWhy"))
        }
    }

    @Test func aRequestThatIsNotTheItemsHasNoWords() throws {
        for waiting in ["a2", nil] {
            var stale = request
            stale["waiting"] = waiting
            #expect(try words(stale) == .missing)
        }
        #expect(try words(nil) == .missing)
    }

    @Test func aRequestSaysWhichOfTheTwoItSends() throws {
        let item = ["waiting": "a1", "caller": "s"]
        #expect(try words(item.merging(["title": "New"]) { $1 }) == .words(label: "Title", author: "The implementer’s words", text: "New"))
        #expect(try words(item.merging(["body": "New why"]) { $1 }) == .words(label: "Description", author: "The implementer’s words", text: "New why"))
        // A push to an open pull request, or a move of its base.
        #expect(try words(item) == .none)
        #expect(try words(item.merging(["title": "\u{200b}", "body": " \n"]) { $1 }) == .none)
    }

    @Test(arguments: ["merge:m1", "retarget:r1", "permission:p1", "repository:r1", "map-tiles"])
    func onlyAPublishHasWords(operation: String) throws {
        #expect(try words(request, operation: operation) == .none)
        #expect(try words(nil, operation: operation) == .none)
    }

    @Test(arguments: [4_000, 60_000])
    func aLongDescriptionIsWhole(length: Int) throws {
        var request = request
        let body = String(repeating: "0123456789", count: length / 10)
        request["body"] = body
        #expect(try words(request) == .words(label: "Title and description", author: "The implementer’s words", text: "Fix it\n\n" + body))
    }

    @Test func aDescriptionIsPlainText() throws {
        var request = request
        request["title"] = "F\u{200b}ix\u{202e} it"
        request["body"] = "[here](https://example.com) ![i](https://example.com/i.png)\r\n**b**\u{2066}\u{feff}"
        #expect(try words(request) == .words(
            label: "Title and description", author: "The implementer’s words",
            text: "Fix it\n\n[here](https://example.com) ![i](https://example.com/i.png)\n**b**"
        ))
    }
}
