import SwiftUI
import Testing
import UIKit
import WiffletreeKit
@testable import Wiffletree

/// What a person decides on in the Inbox must show whole. The real views are laid out in a list in
/// a window, since it is a list row that offers its content a height to share out.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct InboxTextTests {
    /// The narrowest iPhone that runs iOS 26, and the iPhone 17e.
    nonisolated static let widths: [CGFloat] = [375, 390]
    nonisolated static let sizes: [DynamicTypeSize] = [.large, .xxLarge, .accessibility5]

    @Test(arguments: widths, sizes)
    func aQuestionCardShowsEveryAnswerWhole(width: CGFloat, size: DynamicTypeSize) async throws {
        let model = try await inbox(.question(longQuestion, options: answers))
        let layouts = try await textLayouts(width: width, size: size) { try card(model) }
        // The header, the question and the four answers.
        #expect(layouts.count == 6)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    /// Here the question is shorter than what follows it, so the answers aren't all a shared-out
    /// height would cut.
    @Test(arguments: widths, sizes)
    func aShortQuestionOverLongContextShowsWhole(width: CGFloat, size: DynamicTypeSize) async throws {
        let model = try await inbox(.question("Where should readings go?\n\n" + longQuestion, options: answers))
        let layouts = try await textLayouts(width: width, size: size) { try card(model) }
        #expect(layouts.count == 7)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    @Test(arguments: widths, sizes)
    func anApprovalShowsItsTextAndUnbrokenButtonTitles(width: CGFloat, size: DynamicTypeSize) async throws {
        let model = try await inbox(.publish("Publish the branch?\n\n" + longQuestion))
        let layouts = try await textLayouts(width: width, size: size) { try card(model) }
        // The header, the ask, the label, the rest, that there is no request, Deny and Approve.
        #expect(layouts.count == 7)
        #expect(layouts.filter(\.isTruncated).isEmpty)
        #expect(layouts.suffix(2).map(\.count) == [1, 1])
    }

    @Test(arguments: widths, sizes)
    func theOwnWordsFieldShowsItsPromptAndAllThatIsTyped(width: CGFloat, size: DynamicTypeSize) async throws {
        let model = try await inbox(.question(longQuestion, options: answers))
        let window = try show(try card(model), width: width, size: size)
        defer { window.isHidden = true }
        try await settle()
        let field = try #require(window.firstDescendant { $0 is UITextField || $0 is UITextView })
        let prompt = try #require(field.firstDescendant { ($0 as? UILabel)?.text == "Answer in your own words…" })
        expectRoom(for: prompt)

        field.becomeFirstResponder()
        try #require(field as? any UITextInput).insertText(answers.joined(separator: ". "))
        try await settle()
        expectRoom(for: field)
    }

    /// Fails if the view is smaller than what it holds takes at its width.
    private func expectRoom(for view: UIView, sourceLocation: SourceLocation = #_sourceLocation) {
        let needed = view.sizeThatFits(CGSize(width: view.bounds.width, height: .greatestFiniteMagnitude))
        #expect(needed.width <= view.bounds.width + 1, sourceLocation: sourceLocation)
        #expect(needed.height <= view.bounds.height + 1, sourceLocation: sourceLocation)
    }

    @Test(arguments: widths, sizes)
    func theAnsweredListShowsQuestionsAndAnswersWhole(width: CGFloat, size: DynamicTypeSize) async throws {
        var history: [InboxModel.Decided] = []
        for prompt in ["Where should readings go?", longQuestion] {
            let item = try #require(try await inbox(.question(prompt, options: [])).open.first)
            history.append(InboxModel.Decided(item: item, outcome: .chose(answers.joined(separator: ". ")), at: nil))
        }
        let layouts = try await textLayouts(width: width, size: size) { AnsweredList(history: history) }
        // The section's title, and each row's question and answer.
        #expect(layouts.count == 5)
        #expect(layouts.filter(\.isTruncated).isEmpty)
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

    private func inbox(_ attention: TestAttention) async throws -> InboxModel {
        let connection = FakeConnection(snapshot: try attention.snapshot())
        let host = LiveHost(id: .demo, paired: nil, lastSeen: nil, connect: { connection })
        connection.yield(.connected(address: HostAddress(host: "studio.local"), level: .control))
        for _ in 0..<200 where host.snapshot == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        return InboxModel(host: host)
    }

    private func show(_ view: some View, width: CGFloat, size: DynamicTypeSize) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        // Tall enough that the whole card is on screen at the largest size.
        window.frame = CGRect(x: 0, y: 0, width: width, height: 6000)
        window.rootViewController = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
        window.makeKeyAndVisible()
        return window
    }

    /// A list settles on a row's height over several passes.
    private func settle() async throws {
        try await Task.sleep(for: .seconds(1))
    }

    /// The layout of every `Text` in the view, top to bottom, once the view has settled.
    private func textLayouts(
        width: CGFloat, size: DynamicTypeSize, of view: () throws -> some View
    ) async throws -> [Text.Layout] {
        var layouts: [Text.Layout] = []
        let reporting = try view().overlayPreferenceValue(Text.LayoutKey.self) { anchored in
            Color.clear.onChange(of: anchored.map(\.layout), initial: true) { _, latest in layouts = latest }
        }
        let window = try show(reporting, width: width, size: size)
        defer { window.isHidden = true }
        try await settle()
        return layouts
    }
}

private struct TestAttention {
    let operationID: String
    let prompt: String
    let options: [String]

    static func question(_ prompt: String, options: [String]) -> Self {
        Self(operationID: "question:1", prompt: prompt, options: options)
    }

    static func publish(_ prompt: String) -> Self {
        Self(operationID: "publish:1", prompt: prompt, options: [])
    }

    func snapshot() throws -> Snapshot {
        let json: [String: Any] = [
            "projects": [["id": "p", "name": "Tide alerts"]],
            "sessions": [[
                "id": "s", "projectId": "p", "name": "Tide alerts", "role": "project_orchestrator",
                "provider": "claude", "status": "ready",
            ]],
            "attention": [[
                "id": "a", "projectId": "p", "sessionId": "s", "operationId": operationID,
                "prompt": prompt, "options": options,
            ]],
        ]
        return try JSONDecoder().decode(Snapshot.self, from: JSONSerialization.data(withJSONObject: json))
    }
}

private extension UIView {
    func firstDescendant(where matches: (UIView) -> Bool) -> UIView? {
        if matches(self) { return self }
        for subview in subviews {
            if let match = subview.firstDescendant(where: matches) { return match }
        }
        return nil
    }
}

private let longQuestion = """
    How should the tide station keep its readings? This decides the storage design, so I would settle \
    it before any spike. The brief gives each station a small computer, and that computer can lose \
    power at any time, so a cache in memory cannot be the real record. I recommend that readings \
    survive a power cut, with a damaged card covered by a nightly copy to the harbour office. Someone \
    who removes the card would be out of scope.
    """

/// Three long and one shorter, as the card that showed the cut had them.
private let answers = [
    "Survives a power cut; a nightly copy to the harbour office covers a damaged card",
    "Survives a clean restart only: keep readings in memory and write them out on shutdown",
    "Also survives a lost station: send every reading to the office as soon as it arrives",
    "Two levels: basic for sheltered stations, strong once a station faces the sea",
]
