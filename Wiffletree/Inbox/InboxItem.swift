import Foundation
import WiffletreeKit

/// An Inbox item as its card shows it: what kind it is, where it comes from and what it asks.
struct InboxItem: Identifiable {
    enum Kind: Equatable {
        case question
        case publish
        /// `pullRequestURL` opens the pull request on GitHub, where only the human merges into
        /// a protected base (design call 7).
        case merge(isProtected: Bool, pullRequestURL: URL?)
        /// A permission, a retarget or a repository request: approved or denied, like a publish.
        case approval(String)
    }

    let attention: Attention
    let kind: Kind
    let projectName: String
    /// Who asks: "Coordinator" for a project's coordinator, else the agent's name.
    let asker: String
    /// An approval's ask and its marked text; nil for a question.
    let approval: ApprovalText?
    /// A publish's title and description.
    let words: PublishWords

    var id: String { attention.id }

    /// Where a hand check's pull request is, and its page on GitHub.
    let handCheckPlace: String?
    let handCheckURL: URL?

    /// What the human is to try, for an item that asks it.
    var handCheck: HandCheck? { attention.handCheck }
    /// Agents' words the card shows apart from its own.
    var marked: ApprovalText.Marked? { handCheck?.marked ?? approval?.marked }

    /// A hand check's or an approval's ask, or a question's first paragraph, the question itself.
    var title: String { handCheck?.ask ?? approval?.ask ?? paragraphs.first ?? attention.prompt }

    /// The rest of a question, the context.
    var detail: String? {
        guard approval == nil, handCheck == nil else { return nil }
        let rest = paragraphs.dropFirst().joined(separator: "\n\n")
        return rest.isEmpty ? nil : rest
    }

    var isQuestion: Bool { kind == .question }

    /// Only a question can be dismissed; the others are approved or denied (design call 8). A
    /// UI evaluator run's Start card is answered too: dismissed, its run would wait forever.
    var canDismiss: Bool { isQuestion && !attention.operationID.hasPrefix("evaluation:start:") }

    /// What the card's header says the item is, such as "Publish".
    var kindTitle: String {
        switch kind {
        case .question: handCheck == nil ? asker : "Hand check"
        case .publish: "Publish"
        case .merge: "Merge"
        case .approval(let title): title
        }
    }

    var systemImage: String {
        switch kind {
        case .question: handCheck == nil ? "questionmark.bubble" : "eye"
        case .publish: "arrow.triangle.pull"
        case .merge: "arrow.triangle.merge"
        case .approval: "checkmark.shield"
        }
    }

    /// The approve button's word: "Merge" for a merge, else "Approve".
    var approveTitle: String {
        if case .merge = kind { "Merge" } else { "Approve" }
    }

    private var paragraphs: [String] {
        attention.prompt.components(separatedBy: "\n\n").filter { !$0.isEmpty }
    }

    init(_ attention: Attention, in snapshot: Snapshot) {
        self.attention = attention
        approval = ApprovalText(attention)
        let answer = attention.handCheck.flatMap { snapshot.answer(of: $0.ticketID, number: $0.number) }
        handCheckPlace = attention.handCheck?.place(answer)
        handCheckURL = answer?.githubURL
        words = PublishWords(attention, in: snapshot)
        kind = Self.kind(of: attention, in: snapshot)
        projectName = snapshot.projects.first { $0.id == attention.projectID }?.name ?? "Project"
        let session = snapshot.sessions.first { $0.id == attention.sessionID }
        asker = session.map(Self.asker) ?? "Agent"
    }

    /// The coordinator by its role, a council member as any agent, and every other by its name.
    private static func asker(_ session: Session) -> String {
        switch session.role {
        case .projectOrchestrator: "Coordinator"
        case .councilMember: "Agent"
        default: session.name
        }
    }

    private static func kind(of attention: Attention, in snapshot: Snapshot) -> Kind {
        switch attention.approval {
        case .publish:
            return .publish
        case .merge:
            // The host asks only about unprotected bases; the ticket says whether that still holds.
            let ticket = snapshot.tickets.first { $0.merging?.stage.item == attention.id }
            return .merge(
                isProtected: ticket.map(snapshot.mergesIntoProtectedBranch) ?? false,
                pullRequestURL: ticket?.pullRequest.flatMap { URL(string: $0.url) }
            )
        case .permission: return .approval("Permission")
        case .retarget: return .approval("Retarget")
        case .repository: return .approval("Repository")
        case nil: return .question
        }
    }
}
