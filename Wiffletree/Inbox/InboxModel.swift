import Foundation
import Observation
import WiffletreeKit

/// The host's Inbox (design call 2): its open items newest first, sent at once when answered
/// (design call 8), and the Answered history.
///
/// A host's snapshot lists only open items, so the history is what this iPhone saw: what it
/// answered, and the items that left the Inbox otherwise: answered on the Mac, or by an answer
/// from here whose reply was lost.
@MainActor
@Observable
final class InboxModel {
    /// A decided item, newest first in `history`.
    struct Decided: Identifiable {
        enum Outcome: Equatable {
            /// A question answered here, with a choice or in the human's own words.
            case chose(String)
            case approved
            case denied
            case dismissed
            /// Answered before this iPhone saw it, with the answer the host kept.
            case answered(String)
            /// Gone from the Inbox while this iPhone watched, so answered on the Mac.
            case elsewhere
            /// A hand check its coordinator's mark no longer waits for.
            case withdrawn
            /// An answer or a dismissal was sent here, its reply lost, and the item is now decided:
            /// by it, or on the Mac.
            case alreadyAnswered
        }

        let item: InboxItem
        let outcome: Outcome
        /// When this iPhone saw it decided; nil when it was decided before.
        let at: Date?

        var id: String { item.id }

        /// Where it was asked, what was decided and when, as in "Tide alerts · approved · 8:10".
        var summary: String {
            [item.projectName, outcomeText, at?.formatted(date: .omitted, time: .shortened)]
                .compactMap(\.self)
                .joined(separator: " · ")
        }

        private var outcomeText: String {
            switch outcome {
            case .chose(let answer): "you chose \(answer)"
            case .approved: "approved"
            case .denied: "denied"
            case .dismissed: "dismissed, not answered"
            case .withdrawn: "withdrawn, not answered"
            case .answered(let answer): "answered “\(answer)”"
            // The host also withdraws a hand check by itself, and a snapshot doesn't say which.
            case .elsewhere: item.handCheck == nil ? "answered on the Mac" : "answered on the Mac or withdrawn"
            case .alreadyAnswered: item.handCheck == nil ? "answered" : "answered or withdrawn"
            }
        }
    }

    /// The answers the host takes for an approval: `approved`, or anything else as denied.
    static let approved = "approved"
    static let denied = "denied"
    /// What the host records for a dismissed question.
    static let dismissedAnswer = "Dismissed by the human"

    let host: LiveHost
    private(set) var history: [Decided] = []
    /// The host's refusal for each item, such as a stale answer, until it is tried again.
    private(set) var errors: [String: String] = [:]
    /// The same, when Face ID or the host's check had a part in it, or the answer may have arrived.
    private(set) var lines: [String: FaceIDLine] = [:]
    /// Items whose line is for a dismissal, which its button tries again.
    @ObservationIgnored private var failedDismissals: Set<String> = []
    /// Items whose answer is on its way.
    private(set) var sending: Set<String> = []
    /// What is entered for the open items and not sent, and answers not confirmed.
    private var answers: [String: SavedAnswer]
    /// Items an answer or a dismissal was sent for, or may have been before a relaunch, whose reply
    /// may have been lost.
    @ObservationIgnored private var attempted: Set<String>

    /// Items this iPhone has seen open, to notice those that leave the Inbox.
    @ObservationIgnored private var seenOpen: [String: InboxItem] = [:]
    @ObservationIgnored private var decidedIDs: Set<String> = []
    @ObservationIgnored private let now: () -> Date

    init(host: LiveHost, now: @escaping () -> Date = Date.init) {
        self.host = host
        self.now = now
        let saved = host.paired.flatMap { host.drafts?.answers(on: $0.id) } ?? [:]
        answers = saved
        attempted = Set(saved.filter { $0.value.unsent != nil }.keys)
        watchSnapshot()
        if let paired = host.paired {
            host.drafts?.observeAnswers(on: paired.id) { [weak self] in self?.answersMerged(on: paired.id) }
        }
    }

    /// Answers that could not be read before were merged with what was entered since.
    private func answersMerged(on id: KeyID) {
        guard let merged = host.drafts?.answers(on: id) else { return }
        attempted.formUnion(merged.filter { $0.value.unsent != nil && answers[$0.key]?.unsent == nil }.keys)
        answers = merged
        if host.snapshot != nil { noteSnapshot() }
    }

    /// Open items, newest first, without those just decided here.
    var open: [InboxItem] {
        guard let snapshot = host.snapshot else { return [] }
        return snapshot.attention.reversed()
            .filter { $0.answer == nil && !decidedIDs.contains($0.id) }
            .map { InboxItem($0, in: snapshot) }
    }

    var terminalNotes: [TerminalNote] { host.snapshot?.terminalNotes ?? [] }

    var controlNotes: [ControlNote] { host.controlNotes }

    /// Whether the host takes answers from this iPhone now. While it is not connected, its last
    /// known items stay, with nothing to approve.
    var canAnswer: Bool { host.level == .control && host.isConnected }

    /// Sends a question's answer: one of its options or the human's own words.
    func answer(_ item: InboxItem, with text: String) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        await resolve(item, .chose(text), with: text)
    }

    func approve(_ item: InboxItem) async {
        await resolve(item, .approved, with: Self.approved)
    }

    func deny(_ item: InboxItem) async {
        await resolve(item, .denied, with: Self.denied)
    }

    /// Why an answer that was not sent before can't be sent now.
    var unsentBlock: String? {
        host.level == .control ? host.connectionNotice?.text : host.level.explanation
    }

    /// A tap on a Face ID line's button: what failed, the dismissal or the answer, once more.
    func retry(_ item: InboxItem) async {
        if failedDismissals.contains(item.id) {
            await dismiss(item)
        } else {
            await sendUnsent(item)
        }
    }

    /// Sends the answer that was not sent before, for a tap on its Send.
    func sendUnsent(_ item: InboxItem) async {
        guard unsentBlock == nil, let answer = unsentAnswer(to: item) else { return }
        if item.isQuestion {
            await self.answer(item, with: answer)
        } else if answer == Self.approved {
            await approve(item)
        } else {
            await deny(item)
        }
    }

    /// An answer sent here that the host has not confirmed, even before iOS ended the app.
    func unsentAnswer(to item: InboxItem) -> String? {
        sending.contains(item.id) ? nil : answers[item.id]?.unsent
    }

    func ownWords(for item: InboxItem) -> String {
        answers[item.id]?.ownWords ?? ""
    }

    /// Keeps what is being written. Editing own words that were not sent drops them as the answer.
    func setOwnWords(_ words: String, for item: InboxItem) {
        var answer = answers[item.id] ?? SavedAnswer()
        // The card of an item that was just decided may still write to it.
        guard answer.ownWords != words, !decidedIDs.contains(item.id) else { return }
        if answer.unsent == answer.ownWords.trimmingCharacters(in: .whitespacesAndNewlines) { answer.unsent = nil }
        answer.ownWords = words
        keep(answer, for: item.id)
    }

    private func keep(_ answer: SavedAnswer, for id: String) {
        answers[id] = answer.isEmpty ? nil : answer
        if let paired = host.paired { host.drafts?.update(answer, to: id, on: paired.id) }
    }

    /// Writes the answer down, then sends it.
    private func resolve(_ item: InboxItem, _ outcome: Decided.Outcome, with text: String) async {
        guard !sending.contains(item.id) else { return }
        var answer = answers[item.id] ?? SavedAnswer()
        answer.unsent = text
        keep(answer, for: item.id)
        let asked = item.isQuestion ? "answer" : outcome == .denied ? "deny" : "approve"
        let reason = "Face ID to \(asked) on \(host.name)"
        await send(item, outcome, tap: ControlTap(reason: reason)) { [host] connection, tap in
            if let paired = host.paired { await host.drafts?.saveAnswer(to: item.id, on: paired.id) }
            return try await connection.request(ResolveAttentionCommand(id: item.id, answer: text), from: tap)
        }
    }

    /// Clears a question without answering it or waking its asker. The host refuses it for an
    /// approval, and the refusal shows on the card.
    func dismiss(_ item: InboxItem) async {
        await send(item, .dismissed, tap: ControlTap(reason: "Face ID to dismiss on \(host.name)")) {
            try await $0.request(DismissAttentionCommand(id: item.id), from: $1)
        }
    }

    private func send(
        _ item: InboxItem, _ outcome: Decided.Outcome, tap: ControlTap,
        _ request: (any HostConnection, ControlTap) async throws -> Attention
    ) async {
        guard !sending.contains(item.id) else { return }
        sending.insert(item.id)
        errors[item.id] = nil
        lines[item.id] = nil
        failedDismissals.remove(item.id)
        let wasAttempted = attempted.contains(item.id)
        do {
            _ = try await request(host.connection, tap)
            sending.remove(item.id)
            decide(item, outcome, at: now())
        } catch {
            sending.remove(item.id)
            if wasAttempted && (error as? ConnectionError)?.isAlreadyResolved == true {
                decide(item, .alreadyAnswered, at: now())
                return
            }
            let arrived = mayHaveArrived(error)
            let ask: FaceIDAsk = outcome == .dismissed ? .dismissal : .answer(hasWords: !ownWords(for: item).isEmpty)
            if let line = FaceIDLine(failure: error, ask: ask, host: host.name) {
                lines[item.id] = line
                if ask == .dismissal { failedDismissals.insert(item.id) }
            } else if arrived && !item.isQuestion {
                lines[item.id] = FaceIDLine(
                    title: "\(host.name)'s answer didn't come",
                    text: "It may have been \(outcome == .denied ? "denied" : "approved"). Reading the item again before you decide.",
                    icon: .offline)
                host.refresh()
            }
            errors[item.id] = lines[item.id]?.title ?? host.failureText(error)
            if arrived { attempted.insert(item.id) }
            // The item may have left the Inbox while its answer was on its way.
            if host.snapshot != nil { Task { noteSnapshot() } }
        }
    }

    // MARK: - History

    private func watchSnapshot() {
        withObservationTracking {
            _ = host.snapshot
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.noteSnapshot()
                self?.watchSnapshot()
            }
        }
        noteSnapshot()
    }

    /// Moves to the history the items decided since the last snapshot, and remembers the open ones.
    /// A restarted connection has no snapshot, and the Inbox starts over with it: the demo started
    /// over reopens the items it decided.
    private func noteSnapshot() {
        guard let snapshot = host.snapshot else {
            history = []
            errors = [:]
            lines = [:]
            seenOpen = [:]
            decidedIDs = []
            if host.isDemo {
                answers = [:]
                attempted = []
            }
            return
        }
        for attention in snapshot.attention where !sending.contains(attention.id) {
            if let answer = attention.answer {
                // A host that keeps decided items, such as the demo, says how.
                let item = InboxItem(attention, in: snapshot)
                decide(item, Self.outcome(of: answer, for: item), at: seenOpen[attention.id] == nil ? nil : now())
            } else {
                seenOpen[attention.id] = InboxItem(attention, in: snapshot)
            }
        }
        let listed = Set(snapshot.attention.map(\.id))
        for (id, item) in seenOpen where !listed.contains(id) && !sending.contains(id) {
            decide(item, attempted.contains(id) ? .alreadyAnswered : .elsewhere, at: now())
        }
        for id in answers.keys where !listed.contains(id) && !sending.contains(id) { keep(SavedAnswer(), for: id) }
    }

    private func decide(_ item: InboxItem, _ outcome: Decided.Outcome, at date: Date?) {
        seenOpen[item.id] = nil
        guard decidedIDs.insert(item.id).inserted else { return }
        attempted.remove(item.id)
        if answers[item.id] != nil { keep(SavedAnswer(), for: item.id) }
        errors[item.id] = nil
        lines[item.id] = nil
        let decided = Decided(item: item, outcome: outcome, at: date)
        // Newest first; those decided before this iPhone saw them go last.
        if date == nil { history.append(decided) } else { history.insert(decided, at: 0) }
    }

    private static func outcome(of answer: String, for item: InboxItem) -> Decided.Outcome {
        switch item.handCheck?.unanswered {
        case HandCheck.Unanswered.dismissed?: return .dismissed
        case HandCheck.Unanswered.withdrawn?: return .withdrawn
        default: break
        }
        if answer == dismissedAnswer { return .dismissed }
        if item.isQuestion { return .answered(answer) }
        return answer == approved ? .approved : .denied
    }
}
