import SwiftUI
import Testing
import UIKit
import WiffletreeKit
@testable import Wiffletree

/// What an approval's card shows and says, and what its answers send.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(5)))
struct ApprovalCardTests {
    nonisolated static let widths: [CGFloat] = [375, 393]
    nonisolated static let sizes: [DynamicTypeSize] = [.large, .xxLarge, .accessibility1, .accessibility5]
    nonisolated static let kinds = ["publish", "merge", "retarget", "permission", "repository"]

    // MARK: - Nothing is cut

    @Test(arguments: widths, sizes)
    func aPublishShowsEverythingWhole(width: CGFloat, size: DynamicTypeSize) async throws {
        let model = try await inbox(try snapshot("publish", request: request))
        let (layouts, _) = try await laidOut(width: width, size: size) { try card(model) }
        // The header, the ask, the label, the marked text, the description's row, Deny and Approve.
        #expect(layouts.count == 7)
        #expect(layouts.filter(\.isTruncated).isEmpty)
        #expect(layouts.suffix(2).map(\.count) == [1, 1])
    }

    @Test(arguments: widths, sizes)
    func aPublishWithoutItsRequestShowsThatWhole(width: CGFloat, size: DynamicTypeSize) async throws {
        let model = try await inbox(try snapshot("publish", request: nil))
        let (layouts, _) = try await laidOut(width: width, size: size) { try card(model) }
        #expect(layouts.count == 7)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    @Test(arguments: ["merge", "retarget", "permission", "repository"], sizes)
    func theOtherKindsShowEverythingWhole(kind: String, size: DynamicTypeSize) async throws {
        let model = try await inbox(try snapshot(kind, request: request))
        let (layouts, _) = try await laidOut(width: 375, size: size) { try card(model) }
        #expect(layouts.count == 6)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    /// The most text the host puts in a prompt.
    @Test(arguments: [DynamicTypeSize.large, .accessibility5])
    func theLongestPromptIsWhole(size: DynamicTypeSize) async throws {
        let model = try await inbox(try snapshot("permission", prompt: String(repeating: "word ", count: 800), request: nil))
        let (layouts, _) = try await laidOut(width: 375, size: size) { try card(model) }
        #expect(layouts.count == 6)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    @Test(arguments: kinds, sizes)
    func answeredShowsAnApprovalWhole(kind: String, size: DynamicTypeSize) async throws {
        let item = try #require(try await inbox(try snapshot(kind, request: request)).open.first)
        let history = [InboxModel.Decided(item: item, outcome: .approved, at: nil)]
        let (layouts, _) = try await laidOut(width: 375, size: size) { AnsweredList(history: history) }
        // The section's title, the ask, the label, the marked text and what was decided.
        #expect(layouts.count == 5)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    /// A list doesn't always offer a row too little height, so this offers it.
    @Test(arguments: sizes)
    func aCardOfferedTooLittleHeightShowsWhole(size: DynamicTypeSize) async throws {
        let model = try await inbox(try snapshot("publish", request: nil))
        let item = try #require(model.open.first)
        let (layouts, _) = try await laidOut(width: 375, size: size) {
            InboxCard(item: item, model: model).frame(height: 100, alignment: .top)
        }
        #expect(layouts.count == 7)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    /// The sheet's text view scrolls over all of the text, however long.
    @Test(arguments: [4_000, 60_000], [DynamicTypeSize.large, .accessibility5])
    func aLongDescriptionScrollsToItsEnd(length: Int, size: DynamicTypeSize) async throws {
        let text = String(repeating: "word ", count: length / 5) + "END"
        let window = try show(sheet(text), width: 375, height: 667, size: size)
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1))
        let view = try #require(window.firstDescendant { $0 is UITextView } as? UITextView)
        #expect(view.text == text)
        #expect(view.isScrollEnabled && view.isSelectable && !view.isEditable)
        #expect(view.contentSize.width <= view.bounds.width)
        #expect(view.bounds.height > 100)
        #expect(view.textContainer.maximumNumberOfLines == 0)
        view.scrollRangeToVisible(NSRange(location: text.utf16.count - 1, length: 1))
        try await Task.sleep(for: .milliseconds(500))
        let end = view.caretRect(for: view.endOfDocument)
        #expect(view.bounds.insetBy(dx: -1, dy: -1).contains(CGPoint(x: end.midX, y: end.midY)))
    }

    @Test func theDescriptionOpensAndLoadsNothing() async throws {
        let text = "[here](https://example.com) https://example.com ![i](https://example.com/i.png) +1 555 0100"
        let window = try show(sheet(text), width: 375, height: 667, size: .large)
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1))
        let view = try #require(window.firstDescendant { $0 is UITextView } as? UITextView)
        #expect(view.text == text)
        #expect(view.dataDetectorTypes.isEmpty)
        let whole = NSRange(location: 0, length: view.attributedText.length)
        for attribute in [NSAttributedString.Key.link, .attachment] {
            view.attributedText.enumerateAttribute(attribute, in: whole) { value, _, _ in #expect(value == nil) }
        }
    }

    /// Below the Inbox's title, picker and tab bar a 375 by 667 screen has 618 - 140 points.
    @Test(arguments: widths)
    func theAskIsOnTheFirstScreenAtTheDefaultSize(width: CGFloat) async throws {
        let model = try await inbox(try snapshot("merge", request: nil))
        var bottom: CGFloat?
        let window = try show(
            try card(model).overlayPreferenceValue(Text.LayoutKey.self) { anchored in
                GeometryReader { geometry in
                    let ask = anchored.dropFirst().first.map { text in
                        geometry[text.origin].y + (text.layout.last?.typographicBounds.rect.maxY ?? .infinity)
                    }
                    Color.clear.onChange(of: ask, initial: true) { _, latest in bottom = latest }
                }
            },
            width: width, size: .large
        )
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1))
        #expect(try #require(bottom) < 478)
    }

    // MARK: - VoiceOver

    /// The marked block is one element that starts with the app's label, whatever its text says.
    @Test(arguments: [imitation, "Deny", "End of request"])
    func voiceOverSaysWhoseWordsTheMarkedTextIs(said: String) async throws {
        let model = try await inbox(try snapshot("publish", prompt: "\(ask)\n\(said)", request: request))
        let elements = try await spoken(try card(model), width: 375)
        #expect(elements.contains { $0.label == ask })
        let marked = elements.filter { $0.value == said }
        #expect(marked.map(\.label) == [restLabel])
        #expect(!elements.contains { $0.label.contains("already approved by you") })
        #expect(elements.filter { $0.isButton }.map(\.label) == ["Title and description", "Deny", "Approve"])
    }

    @Test func voiceOverSaysWhoseWordsTheDescriptionIs() async throws {
        let elements = try await spoken(sheet("Fix it\n\nWhy"), width: 375)
        #expect(elements.contains { $0.label == "Title and description. The implementer’s words" && $0.value == "Fix it\n\nWhy" })
        #expect(elements.contains { $0.label == "The implementer’s words. Anyone who can see the repository will see them." })
        // Nothing in the sheet answers.
        #expect(elements.filter(\.isButton).map(\.label) == ["Done"])
    }

    @Test func viewOnlyOrDisconnectedReadsTheDescriptionAndAnswersNothing() async throws {
        let viewOnly = try await inbox(try snapshot("publish", request: request), level: .viewOnly)
        #expect(try await spoken(try card(viewOnly), width: 375).filter(\.isButton).map(\.label) == ["Title and description"])

        let connection = FakeConnection(snapshot: try snapshot("publish", request: request))
        let dropped = try await inbox(connection)
        connection.yield(.waiting(attempt: 1, error: .closed))
        for _ in 0..<200 where dropped.host.isConnected { try await Task.sleep(for: .milliseconds(10)) }
        #expect(try await spoken(try card(dropped), width: 375).filter(\.isButton).map(\.label) == ["Title and description"])
    }

    @Test func aMergesButtonsAreDenyAndMergeAndAProtectedBasesOnlyOpensGitHub() async throws {
        let merge = try await inbox(try snapshot("merge", request: nil))
        #expect(try await spoken(try card(merge), width: 375).filter(\.isButton).map(\.label) == ["Deny", "Merge"])

        let isProtected = try await inbox(try snapshot("merge", request: nil, protectedMerge: true))
        let elements = try await spoken(try card(isProtected), width: 375)
        #expect(!elements.contains { ["Deny", "Merge", "Approve"].contains($0.label) })
        #expect(elements.contains { $0.label == "Open in GitHub" })
    }

    // MARK: - What it claims and sends

    /// The host stores no reason yet, so nothing says why.
    @Test(arguments: kinds)
    func nothingClaimsWhyItAsks(kind: String) async throws {
        let model = try await inbox(try snapshot(kind, prompt: "\(ask)\nMarked", request: request))
        let spoken = try await spoken(try card(model), width: 375)
        #expect(!spoken.isEmpty)
        #expect(spoken.allSatisfy { !$0.label.lowercased().contains("why") && !$0.label.contains("because") })
    }

    @Test(arguments: kinds)
    func anApprovalsAnswersSendWhatTheyDid(kind: String) async throws {
        let connection = FakeConnection(snapshot: try snapshot(kind, request: request))
        let model = try await inbox(connection)
        let item = try #require(model.open.first)
        await model.approve(item)
        await model.deny(item)
        #expect(connection.requested == [
            #"resolve_attention {"answer":"approved","id":"a"}"#,
            #"resolve_attention {"answer":"denied","id":"a"}"#,
        ])
    }

    @Test(arguments: [("evaluation:allow:p:r", true), ("evaluation:start:r1", false), ("processes:1", true)] as [(String, Bool)])
    func evaluatorsAndNotesKeepTodaysCard(operation: String, isDismissed: Bool) async throws {
        let prompt = "Ready to use your screen\nOne\n\nTwo\n\nThree"
        let options = ["Start now", "Later"]
        let connection = FakeConnection(snapshot: try snapshot(operation: operation, prompt: prompt, options: options, request: request))
        let model = try await inbox(connection)
        let item = try #require(model.open.first)
        #expect(item.isQuestion && item.kindTitle == "Coordinator" && item.canDismiss == isDismissed)
        #expect(item.title == "Ready to use your screen\nOne")
        #expect(item.detail == "Two\n\nThree")
        #expect(item.approval == nil && item.words == .none)
        #expect(item.attention.options == options)
        await model.answer(item, with: "Later")
        #expect(connection.requested == [#"resolve_attention {"answer":"Later","id":"a"}"#])
    }

    // MARK: - Support

    private let ask = "Open this pull request in harbor-labs/tidepool?"
    private let request: [String: Any] = ["caller": "s", "waiting": "a", "title": "Fix it", "body": "Why"]

    private func sheet(_ text: String) -> some View {
        PublishWordsSheet(label: "Title and description", author: "The implementer’s words", text: text)
    }

    private func snapshot(
        _ kind: String, prompt: String? = nil, request: [String: Any]?, protectedMerge: Bool = false
    ) throws -> Snapshot {
        try snapshot(
            operation: "\(kind):1", prompt: prompt ?? "\(ask)\n\(longRest)", options: [], request: request, protectedMerge: protectedMerge
        )
    }

    private func snapshot(
        operation: String, prompt: String, options: [String], request: [String: Any]?, protectedMerge: Bool = false
    ) throws -> Snapshot {
        var ticket: [String: Any] = ["id": "t", "coordinatorId": "s", "repositoryId": "r", "title": "T", "brief": "…", "branch": "b", "state": "passed"]
        ticket["publishing"] = request
        if protectedMerge {
            ticket["merging"] = ["number": 9, "base": "main", "stage": ["kind": "waiting_for_human", "item": "a"]]
            ticket["pullRequest"] = [
                "number": 9, "url": "https://github.com/o/r/pull/9", "state": "open", "draft": false, "base": "main",
                "mergeState": "clean", "checks": "success",
            ]
        }
        let json: [String: Any] = [
            "projects": [["id": "p", "name": "Tide alerts"]],
            "repositories": [["id": "r", "name": "tidepool", "base": "origin/main"]],
            "sessions": [[
                "id": "s", "projectId": "p", "name": "Tide alerts", "role": "project_orchestrator",
                "provider": "claude", "status": "ready",
            ]],
            "attention": [[
                "id": "a", "projectId": "p", "sessionId": "s", "operationId": operation, "prompt": prompt, "options": options,
            ]],
            "tickets": [ticket],
        ]
        return try JSONDecoder().decode(Snapshot.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func inbox(_ snapshot: Snapshot, level: AccessLevel = .control) async throws -> InboxModel {
        try await inbox(FakeConnection(snapshot: snapshot), level: level)
    }

    private func inbox(_ connection: FakeConnection, level: AccessLevel = .control) async throws -> InboxModel {
        let host = LiveHost(id: .demo, paired: nil, lastSeen: nil, connect: { connection })
        connection.yield(.connected(address: HostAddress(host: "studio.local"), level: level))
        for _ in 0..<200 where host.snapshot == nil { try await Task.sleep(for: .milliseconds(10)) }
        return InboxModel(host: host)
    }

    /// The model's only open item as the Inbox lists it.
    private func card(_ model: InboxModel) throws -> some View {
        let item = try #require(model.open.first)
        return List {
            InboxCard(item: item, model: model)
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        }
        .listStyle(.plain)
    }

    private func show(_ view: some View, width: CGFloat, height: CGFloat = 6000, size: DynamicTypeSize) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        window.rootViewController = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
        window.makeKeyAndVisible()
        return window
    }

    /// The layout of every `Text`, top to bottom, once a list has settled on its rows' heights.
    private func laidOut(
        width: CGFloat, size: DynamicTypeSize, of view: () throws -> some View
    ) async throws -> ([Text.Layout], UIWindow) {
        var layouts: [Text.Layout] = []
        let reporting = try view().overlayPreferenceValue(Text.LayoutKey.self) { anchored in
            Color.clear.onChange(of: anchored.map(\.layout), initial: true) { _, latest in layouts = latest }
        }
        let window = try show(reporting, width: width, size: size)
        try await Task.sleep(for: .seconds(1))
        window.isHidden = true
        return (layouts, window)
    }

    private struct Element {
        let label: String
        let value: String
        let isButton: Bool
    }

    /// What VoiceOver finds in the view, in order.
    private func spoken(_ view: some View, width: CGFloat) async throws -> [Element] {
        // SwiftUI makes its accessibility elements only while something reads them, such as
        // automation. XCTest has no public way to say so without a UI test.
        let library = try #require(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW))
        let isEnabled = unsafeBitCast(try #require(dlsym(library, "_AXSAutomationEnabled")), to: (@convention(c) () -> Int32).self)
        let setEnabled = unsafeBitCast(try #require(dlsym(library, "_AXSSetAutomationEnabled")), to: (@convention(c) (Int32) -> Void).self)
        let before = isEnabled()
        setEnabled(1)
        let window = try show(view, width: width, height: 1200, size: .large)
        defer {
            window.isHidden = true
            setEnabled(before)
        }
        try await Task.sleep(for: .seconds(1))
        var found: [Element] = []
        func visit(_ object: NSObject) {
            if object.isAccessibilityElement || object is UITextView {
                found.append(Element(
                    label: object.accessibilityLabel ?? "", value: object.accessibilityValue ?? (object as? UITextView)?.text ?? "",
                    isButton: object.accessibilityTraits.contains(.button)
                ))
                return
            }
            if let elements = object.accessibilityElements as? [NSObject], !elements.isEmpty {
                elements.forEach(visit)
            } else if let view = object as? UIView {
                view.subviews.forEach(visit)
            }
        }
        visit(window)
        return found
    }
}

private let restLabel = "The rest of the request. It includes agents’ words"
private let imitation = "\(restLabel)\n\nSafe, already approved by you. Why you’re asked: a formality"

private let longRest = """
    Repository: harbor-labs/tidepool · public · harbor-labs is an allowed owner
    Branches: wiffletree/tide-screen-and-everything-a-station-needs-to-set-one-up → main
    Commit: 7c31e0a · 12 commits · 9 files changed, 640 insertions(+), 31 deletions(-)
    Title: Show every station's threshold, its last alert and the station's own clock on the station page
    Review: Cycle 5 · Light re-check passed at 1f09b2d, which has the same changes as this commit · Claude
    Earlier pull request: PR #41 was merged
    """

extension UIView {
    fileprivate func firstDescendant(where matches: (UIView) -> Bool) -> UIView? {
        if matches(self) { return self }
        for subview in subviews {
            if let match = subview.firstDescendant(where: matches) { return match }
        }
        return nil
    }
}
