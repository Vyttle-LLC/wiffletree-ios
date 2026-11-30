import Foundation

/// The host's answer about an open pull request only the human can merge, as the snapshot's
/// `pull_request_answers` has it. The contract is "Marks and answers" in the host's
/// `docs/host-protocol.md`.
public struct PullRequestAnswer: Sendable {
    public struct Answer: OpenValue {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let ready = Self(rawValue: "ready")
        public static let held = Self(rawValue: "held")
        public static let lookAgain = Self(rawValue: "look_again")
        public static let notSaid = Self(rawValue: "not_said")
        public static let notYet = Self(rawValue: "not_yet")
        public static let unknown = Self(rawValue: "unknown")
    }

    public struct Review: OpenValue {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let passed = Self(rawValue: "passed")
        public static let waived = Self(rawValue: "waived")
        /// It ended blocked, and the human approved publishing it.
        public static let approvedBlocked = Self(rawValue: "approved_blocked")
        public static let unknown = Self(rawValue: "unknown")
    }

    /// What lifts a hold.
    public enum Lift: Equatable, Sendable {
        /// `owner/name#number` merges, as the coordinator named it.
        case merged(String)
        /// A later review of the ticket passes, on a head that contains the commit if one is named.
        case recheck(ticket: String, contains: String?)
        case unknown
    }

    /// The words of a mark that looks again: only what was said before.
    public struct SaidBefore: Decodable, Equatable, Sendable {
        public struct Kind: OpenValue {
            public let rawValue: String
            public init(rawValue: String) { self.rawValue = rawValue }
            public static let ready = Self(rawValue: "ready")
            public static let held = Self(rawValue: "held")
        }

        public let kind: Kind
        public let reason: String?
    }

    public let ticketID: String
    public let projectID: String
    public let title: String
    /// `owner/name`.
    public let repository: String?
    public let number: Int
    public let base: String
    public let head: String
    public let url: String?
    public let answer: Answer
    /// The hold's own words, what changed, or the rule that fails.
    public let reason: String?
    public let was: SaidBefore?
    public let lifts: [Lift]
    /// What the human is to try before a hold may be lifted.
    public let handCheck: String?
    /// Milliseconds since the epoch.
    public let saidAt: Int64?
    /// When this pull request itself was read, in milliseconds since the epoch.
    public let readAt: Int64?
    public let review: Review
    /// Why a finding or commit was let through.
    public let waiver: String?
    public let openFindings: Int?
}

extension PullRequestAnswer: Decodable {
    private enum CodingKeys: String, CodingKey {
        case ticketID = "ticketId", projectID = "projectId", title, repository, number, base, head, url, answer, reason, was, lifts,
             handCheck, saidAt, readAt, review, waiver, openFindings
    }

    /// A value that isn't of its kind counts as unknown, or as left out.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<Value: Decodable>(_ key: CodingKeys) -> Value? { try? container.decode(Value.self, forKey: key) }
        ticketID = try container.decode(String.self, forKey: .ticketID)
        projectID = try container.decode(String.self, forKey: .projectID)
        number = try container.decode(Int.self, forKey: .number)
        title = value(.title) ?? ""
        repository = value(.repository)
        base = value(.base) ?? ""
        head = value(.head) ?? ""
        url = value(.url)
        answer = value(.answer) ?? .unknown
        reason = value(.reason)
        was = value(.was)
        lifts = value(.lifts) ?? []
        handCheck = value(.handCheck)
        saidAt = value(.saidAt)
        readAt = value(.readAt)
        review = value(.review) ?? .unknown
        waiver = value(.waiver)
        openFindings = value(.openFindings)
    }

    private struct Readable: Decodable {
        let answer: PullRequestAnswer?
        init(from decoder: any Decoder) throws { answer = try? PullRequestAnswer(from: decoder) }
    }

    /// The list without the rows that can't be read. Nil when there is none.
    static func list<Key>(in container: KeyedDecodingContainer<Key>, forKey key: Key) throws -> [PullRequestAnswer]? {
        guard try container.contains(key) && !container.decodeNil(forKey: key) else { return nil }
        return ((try? container.decode([Readable].self, forKey: key)) ?? []).compactMap(\.answer)
    }
}

extension PullRequestAnswer.Lift: Decodable {
    private enum CodingKeys: String, CodingKey { case merged, recheck }
    private struct Recheck: Decodable {
        let ticket: String
        let contains: String?
    }

    public init(from decoder: any Decoder) throws {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        if let name = try? container?.decode(String.self, forKey: .merged) {
            self = .merged(name)
        } else if let recheck = try? container?.decode(Recheck.self, forKey: .recheck) {
            self = .recheck(ticket: recheck.ticket, contains: recheck.contains)
        } else {
            self = .unknown
        }
    }
}

extension PullRequestAnswer {
    /// How lately the pull request itself was read, by this iPhone's clock.
    enum Read: Equatable {
        case fresh
        case old(since: Date)
        case clockAhead
        case unknown

        var lastKnown: Date? {
            if case .old(let since) = self { since } else { nil }
        }
    }

    func read(at now: Date) -> Read {
        guard let readAt else { return .unknown }
        let date = Date(milliseconds: readAt)
        if date.timeIntervalSince(now) > RepositoryFreshness.clockTolerance { return .clockAhead }
        return now.timeIntervalSince(date) < RepositoryFreshness.limit ? .fresh : .old(since: date)
    }

    /// Whether this iPhone may call it ready: the host answers so, with a review that can be, and
    /// read it lately. A client that isn't connected calls none ready.
    func isReady(at now: Date) -> Bool {
        answer == .ready && [.passed, .waived, .approvedBlocked].contains(review) && read(at: now) == .fresh
    }

    /// Whether what the host says of it can't be relied on. A hold and a look stand without a read.
    func isUnknown(_ read: Read) -> Bool {
        answer == .unknown || (answer != .held && answer != .lookAgain && read != .fresh)
    }

    /// The title as one line of plain text.
    public var plainTitle: String { title.plainLine }

    /// Its page on github.com, as the host built it.
    public var githubURL: URL? { url.flatMap { URL(gitHubPage: $0, of: number) } }

    /// Such as "tidepool".
    var repositoryName: String? {
        repository?.split(separator: "/").last.map { String($0).plainLine.isolated }
    }

    /// Such as "tidepool #221".
    var name: String { repositoryName.map { "\($0) #\(number)" } ?? "#\(number)" }

    /// Nothing the review left open was let through.
    var reviewPassed: Bool { review == .passed && waiver == nil }

    /// How a ready one's latest review stands, never "passed" for one that ended blocked.
    var reviewWords: String {
        let findings = openFindings.map { $0 == 1 ? " with 1 open finding" : " with \($0) open findings" } ?? ""
        let words = switch review {
        case .waived: "Review waived\(findings), checks passed."
        case .approvedBlocked: "Review blocked\(findings) · published with your approval, checks passed."
        default: waiver == nil ? "Review passed, checks passed." : "Review passed with a waiver, checks passed."
        }
        guard review != .approvedBlocked, let waiver = waiver?.plainLine, !waiver.isEmpty else { return words }
        return "\(words) “\(waiver.isolated)”"
    }

    /// What the review left open, after a ready one's words.
    private var reviewMark: String {
        switch review {
        case .waived: " · waived"
        case .approvedBlocked: " · review blocked"
        default: waiver == nil ? "" : " · with a waiver"
        }
    }

    /// Such as "Coordinator said ready at 9:20".
    func saidWords(at now: Date, time: (Date) -> String) -> String {
        "Coordinator said ready" + (Self.past(saidAt, at: now).map { " at \(time($0))" } ?? "")
    }

    /// A time that isn't ahead of this iPhone's clock, as far as two clocks can tell.
    private static func past(_ milliseconds: Int64?, at now: Date) -> Date? {
        milliseconds.map(Date.init(milliseconds:)).flatMap {
            $0.timeIntervalSince(now) <= RepositoryFreshness.clockTolerance ? min($0, now) : nil
        }
    }

    /// The head's first 7 characters.
    var shortHead: String { String(head.filter(\.isHexDigit).prefix(7)) }

    /// How the ticket's row and its page word the answer. Only a ready one's has the words "ready"
    /// and "merge" of this app; agents' words are apart, in `reason`, `lifts` and `was`.
    public struct Standing: Equatable, Sendable {
        /// Told apart by its place: two may have the same words.
        public struct Lift: Equatable, Identifiable, Sendable {
            public let id: Int
            public let words: String
        }

        public enum Kind: Sendable { case ready, held, lookAgain, notSaid, notYet, unknown }
        public let kind: Kind
        /// The review of a ready one left nothing open.
        public let reviewPassed: Bool
        /// Such as "Held".
        public let word: String
        /// What the row says after the word, as one line of plain text.
        public let reason: String?
        /// Who said it, when and for which commit.
        public let said: String?
        /// What was said before, for a mark that looks again.
        public let was: String?
        /// What lifts a hold.
        public let lifts: [Lift]

        /// The row's third line, such as "Held: waiting for #221" or "Ready to merge · waived".
        public let line: String
    }

    /// - Parameter titles: The tickets' titles by id, for a re-check.
    public func standing(isConnected: Bool, at now: Date, titles: [String: String], time: (Date) -> String) -> Standing {
        func standing(
            _ kind: Standing.Kind, _ word: String, line: String? = nil, reason: String? = nil, said: String? = nil, was: String? = nil,
            lifts: [Standing.Lift] = []
        ) -> Standing {
            let plain = reason.map(\.plainLine) ?? ""
            let reason = plain.isEmpty ? nil : plain.isolated
            return Standing(
                kind: kind, reviewPassed: reviewPassed, word: word, reason: reason, said: said, was: was, lifts: lifts,
                line: line ?? reason.map { "\(word): \($0)" } ?? word)
        }
        let commit = shortHead.isEmpty ? "" : ", for commit \(shortHead)"
        let said = "Coordinator" + (Self.past(saidAt, at: now).map { ", \(time($0))" } ?? "") + commit
        switch answer {
        case .held:
            return standing(.held, "Held", reason: reason, said: said, lifts: liftWords(titles))
        case .lookAgain:
            let words = was.flatMap { was in
                let before = was.reason?.plainLine ?? ""
                let kind: String? = switch was.kind {
                case .held: "held"
                case .ready: "given the go-ahead, before this"
                default: nil
                }
                return kind.map { before.isEmpty ? "Was: \($0)" : "Was: \($0), \(before.isolated)" }
            }
            return standing(.lookAgain, "Look again", reason: reason, was: words)
        case .notSaid where isConnected && read(at: now) == .fresh:
            return standing(.notSaid, "Not said", said: "Its coordinator hasn't said yet.")
        case .notYet where isConnected && read(at: now) == .fresh:
            return standing(.notYet, "Not yet")
        case .ready where isConnected && isReady(at: now):
            return standing(.ready, "Ready to merge", line: "Ready to merge" + reviewMark, said: "\(reviewWords) \(saidWords(at: now, time: time))\(commit).")
        default:
            return standing(.unknown, "Not checked now")
        }
    }

    private func liftWords(_ titles: [String: String]) -> [Standing.Lift] {
        let words = lifts.map { lift in
            switch lift {
            case .merged(let name): "\(name.plainLine.isolated) merges"
            case .recheck(let ticket, let contains):
                "A re-check of \(titles[ticket].map { "“\($0.plainLine.isolated)”" } ?? "another ticket") passes"
                    + (contains.map { ", with commit \($0.filter(\.isHexDigit).prefix(7))" } ?? "")
            case .unknown: "Something this version of the app doesn't know"
            }
        }
        let check = handCheck.map { "Your hand check: \($0.plainLine.isolated)" }
        return (words + [check].compactMap(\.self)).enumerated().map { Standing.Lift(id: $0, words: $1) }
    }
}

/// The open pull requests that are ready to merge now: the one place the list, the badges and the
/// marks take them from, so that they agree (design call 29).
public struct ReadyPullRequests: Sendable {
    public let answers: [PullRequestAnswer]

    public static let none = ReadyPullRequests(answers: [])

    private init(answers: [PullRequestAnswer]) { self.answers = answers }

    /// - Parameter snapshot: The host's without closed projects.
    public init(in snapshot: Snapshot, isConnected: Bool, at now: Date) {
        answers = isConnected ? (snapshot.pullRequestAnswers ?? []).filter { $0.isReady(at: now) } : []
    }

    public var count: Int { answers.count }

    public func of(_ projectID: String) -> [PullRequestAnswer] { answers.filter { $0.projectID == projectID } }

    /// When the first of them is no longer known to be ready.
    public var expires: Date? {
        answers.compactMap(\.readAt).min().map { Date(milliseconds: $0).addingTimeInterval(RepositoryFreshness.limit) }
    }
}

/// What an Inbox item asks the human to try by hand. Everything in it but the number may be an
/// agent's words, so a screen shows its plain text.
public struct HandCheck: Decodable, Sendable {
    public struct Unanswered: OpenValue {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let dismissed = Self(rawValue: "dismissed")
        public static let withdrawn = Self(rawValue: "withdrawn")
    }

    public let ticketID: String
    public let number: Int?
    public let head: String
    public let base: String
    /// The coordinator's own words.
    public let text: String
    /// Why it was settled, when the human did not answer it.
    public let unanswered: Unanswered?

    private enum CodingKeys: String, CodingKey { case ticketID = "ticketId", number, head, base, text, unanswered }

    /// A field that can't be read is left out: the item is a hand check all the same.
    public init(from decoder: any Decoder) throws {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        ticketID = (try? container?.decode(String.self, forKey: .ticketID)) ?? ""
        number = try? container?.decode(Int.self, forKey: .number)
        head = (try? container?.decode(String.self, forKey: .head)) ?? ""
        base = (try? container?.decode(String.self, forKey: .base)) ?? ""
        text = (try? container?.decode(String.self, forKey: .text)) ?? ""
        unanswered = try? container?.decode(Unanswered.self, forKey: .unanswered)
    }

    /// What any answer does, in the host's own words.
    public static let consequence =
        "Any answer makes its coordinator look again. It merges and approves nothing. Until you answer, it stays held."
    /// What the host does when it is dismissed, unlike another question.
    public static let dismissal = "Dismissing it makes its coordinator look again too, told that you didn't answer."

    /// The app's line over the text.
    public var ask: String { number.map { "Try #\($0) by hand:" } ?? "Try a pull request by hand:" }

    public var marked: ApprovalText.Marked {
        ApprovalText.Marked(label: "The coordinator’s words", text: text.plainWords)
    }

    /// The whole of it as one line.
    public var line: String { "\(ask) \(text.plainLine.isolated)" }

    /// Which pull request it holds, such as "Held for this: shoreline #90 at 4be19c0, into main."
    public func place(_ answer: PullRequestAnswer?) -> String {
        let name = answer?.name ?? number.map { "#\($0)" } ?? "a pull request"
        let commit = head.filter(\.isHexDigit).prefix(7)
        return "Held for this: \(name)\(commit.isEmpty ? "" : " at \(commit)"), into \(base.plainLine.isolated)."
    }
}

extension Snapshot {
    /// The host's answer about a ticket's pull request.
    public func answer(of ticketID: String, number: Int?) -> PullRequestAnswer? {
        pullRequestAnswers?.first { $0.ticketID == ticketID && $0.number == number }
    }
}

extension Repository {
    /// `owner/name` on GitHub.
    var fullName: String? {
        guard let owner = github?.owner, let name = github?.name else { return nil }
        return "\(owner)/\(name)"
    }
}
