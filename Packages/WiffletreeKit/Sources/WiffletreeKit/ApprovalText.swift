// What an approval's card says before the host sends the parts apart: step 1 of
// `design/approval-cards.md`. Only a publish's and a merge's first line is known to be the host's,
// so everything else is marked, whole, and nothing is read out of it.

/// An approval's ask, and the rest of its prompt, which may hold agents' words.
public struct ApprovalText: Equatable, Sendable {
    public struct Marked: Equatable, Sendable {
        /// The app's own line over the text, and what VoiceOver says before it.
        public let label: String
        public let text: String
    }

    public let ask: String
    /// Nil when the ask is all there is.
    public let marked: Marked?

    /// Nil for a question, which is not an approval.
    public init?(_ attention: Attention) {
        guard let approval = attention.approval else { return nil }
        let prompt = attention.prompt.plainWords
        if approval.firstLineIsHosts {
            let lines = prompt.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            if let ask = lines.first, !ask.isBlank {
                self.ask = String(ask)
                marked = Self.marked("The rest of the request", lines.count > 1 ? lines[1] : "")
                return
            }
        }
        ask = "\(approval.title) request"
        marked = Self.marked("The request", prompt[...])
    }

    private static func marked(_ what: String, _ text: Substring) -> Marked? {
        text.isBlank ? nil : Marked(label: "\(what). It includes agents’ words", text: String(text))
    }
}

extension Attention.Approval {
    /// The host builds a publish's and a merge's first line. A retarget's has the ticket's title,
    /// a permission's the agent's tool name and a repository's a name the agent picked.
    fileprivate var firstLineIsHosts: Bool { self == .publish || self == .merge }

    /// Such as "Permission".
    public var title: String { rawValue.uppercasingFirst }
}

/// The title and description a publish sends, to read before deciding.
public enum PublishWords: Equatable, Sendable {
    /// The item has none: it is no publish, or the publish sends only commits or a base.
    case none
    /// The snapshot's request is not the one the item asks about, or there is none.
    case missing
    /// - Parameters:
    ///   - label: Which of the two there are, such as "Title and description".
    ///   - author: Whose words they are, such as "The implementer’s words".
    case words(label: String, author: String, text: String)

    public init(_ attention: Attention, in snapshot: Snapshot) {
        guard attention.approval == .publish else {
            self = .none
            return
        }
        guard let request = snapshot.tickets.lazy.compactMap(\.publishing).first(where: { $0.waiting == attention.id }) else {
            self = .missing
            return
        }
        let parts = [("title", request.title), ("description", request.body)]
            .map { (name: $0, text: $1?.plainWords ?? "") }
            .filter { !$0.text.isBlank }
        guard !parts.isEmpty else {
            self = .none
            return
        }
        let role = snapshot.sessions.first { $0.id == request.caller }?.role
        self = .words(
            label: parts.map(\.name).joined(separator: " and ").uppercasingFirst,
            author: Self.author(role),
            text: parts.map(\.text).joined(separator: "\n\n")
        )
    }

    private static func author(_ role: Session.Role?) -> String {
        switch role {
        case .projectOrchestrator: "The coordinator’s words"
        case .implementer: "The implementer’s words"
        default: "An agent’s words"
        }
    }
}

extension StringProtocol {
    fileprivate var isBlank: Bool { allSatisfy(\.isWhitespace) }
}

extension String {
    fileprivate var uppercasingFirst: String { prefix(1).uppercased() + dropFirst() }

    /// `plainWords` on one line.
    var plainLine: String { plainWords.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// The text, kept from reordering the sentence it is put in.
    var isolated: String {
        unicodeScalars.contains(where: PlainName.isRightToLeft) ? "\u{2068}\(self)\u{2069}" : self
    }

    /// The text as a person is shown what an agent wrote: its lines and tabs, without the
    /// characters that hide, reorder or draw over what is around them. The rules are
    /// `PlainName`'s.
    var plainWords: String {
        var plain = String.UnicodeScalarView()
        var marks = 0
        var afterReturn = false
        for scalar in unicodeScalars {
            defer { afterReturn = scalar == "\r" }
            if scalar == "\n", afterReturn { continue }
            if scalar.breaksLine {
                plain.append("\n")
                marks = 0
            } else if scalar == "\t" || !PlainName.isHidden(scalar) {
                marks = PlainName.isMark(scalar) ? marks + 1 : 0
                if marks <= PlainName.mostMarks { plain.append(scalar) }
            }
        }
        return String(plain)
    }
}

extension Unicode.Scalar {
    /// Line feed, vertical tab, form feed, carriage return, next line, and the line and paragraph
    /// separators.
    fileprivate var breaksLine: Bool {
        switch self {
        case "\u{a}"..."\u{d}", "\u{85}", "\u{2028}", "\u{2029}": true
        default: false
        }
    }
}
