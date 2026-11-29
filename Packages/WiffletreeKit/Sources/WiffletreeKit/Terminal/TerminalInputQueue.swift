import Foundation

/// What was typed and the host has not yet applied. One piece is with the host at a time, and
/// stays here until the host says it applied it. A number given to typing always carries the same
/// bytes, so a resend never types twice. One given to an answer may be given again, once an attach
/// has told that the host did not apply it.
struct TerminalInputQueue {
    struct Piece: Equatable {
        let seq: UInt64
        let bytes: TerminalBytes
        /// The terminal's own, never joined with what was typed.
        var isAnswer = false
    }

    /// Bytes without a number yet, typed by the person or answered by the terminal itself.
    private struct Run {
        var bytes: TerminalBytes
        let isAnswer: Bool
        /// One paste, kept apart from what was typed around it.
        var isPaste = false
        /// Its beginning has a number.
        var isCut = false
    }

    /// More at once than a key sends.
    private static let pasteLength = 64

    /// The most one command may carry.
    static let pieceLimit = 64 * 1024
    /// The most that may wait, the piece with the host included.
    static let limit = 1024 * 1024
    /// The most of it that may be a terminal's own answers, so a flood of queries leaves room to type.
    static let answerLimit = 64 * 1024

    private var piece: Piece?
    private var unsent: [Run] = []
    private var nextSeq: UInt64 = 1

    var isEmpty: Bool { piece == nil && unsent.isEmpty }
    var count: Int { unsent.reduce(piece?.bytes.data.count ?? 0) { $0 + $1.bytes.data.count } }

    /// Takes all of `bytes`, or none of it when too much waits already.
    mutating func append(_ bytes: Data) throws(TerminalError) {
        guard count + bytes.count <= Self.limit else { throw .inputFull }
        add(bytes, isAnswer: false)
    }

    /// Takes an answer of the terminal's own, unless too many wait.
    mutating func appendAnswer(_ bytes: Data) {
        let waiting = unsent.reduce(0) { $0 + ($1.isAnswer ? $1.bytes.data.count : 0) }
        guard waiting + bytes.count <= Self.answerLimit, count + bytes.count <= Self.limit else { return }
        add(bytes, isAnswer: true)
    }

    private mutating func add(_ bytes: Data, isAnswer: Bool) {
        guard !bytes.isEmpty else { return }
        let isPaste = !isAnswer && bytes.count > Self.pasteLength
        if let last = unsent.last, last.isAnswer == isAnswer, !last.isPaste, !isPaste {
            unsent[unsent.count - 1].bytes = TerminalBytes(last.bytes.data + bytes)
        } else {
            unsent.append(Run(bytes: TerminalBytes(bytes), isAnswer: isAnswer, isPaste: isPaste))
        }
    }

    /// Lets go of what has no number yet, and says what of the person's it was. A piece that has
    /// one stays, for its exact resend.
    mutating func dropUnnumbered() -> TerminalSession.DroppedInput? {
        defer { unsent = [] }
        let typed = unsent.filter { !$0.isAnswer }
        guard !typed.isEmpty else { return nil }
        return .init(typed: typed.contains { !$0.isCut }, restOfPaste: typed.contains(where: \.isCut))
    }

    /// Lets go of the answers that have no number yet: what asked has moved on.
    mutating func dropAnswers() {
        unsent.removeAll(where: \.isAnswer)
    }

    /// The piece to send, the same one until the host has applied it; nil when there is nothing.
    mutating func next() -> Piece? {
        if piece == nil, let isAnswer = unsent.first?.isAnswer {
            var bytes = Data()
            while bytes.count < Self.pieceLimit, let run = unsent.first, run.isAnswer == isAnswer {
                let taken = run.bytes.data.prefix(Self.pieceLimit - bytes.count)
                bytes += taken
                if taken.count == run.bytes.data.count {
                    unsent.removeFirst()
                } else {
                    unsent[0].bytes = TerminalBytes(Data(run.bytes.data.dropFirst(taken.count)))
                    unsent[0].isCut = run.isPaste
                }
            }
            piece = Piece(seq: nextSeq, bytes: TerminalBytes(bytes), isAnswer: isAnswer)
        }
        return piece
    }

    /// The host answered a piece, and expects `next`.
    mutating func applied(_ piece: Piece, next: UInt64) throws(ConnectionError) {
        guard next == piece.seq + 1 else { throw .unexpectedMessage("the reply to terminal_input") }
        try hostExpects(next)
    }

    /// Whether the piece with the host is an answer.
    var sendsAnswer: Bool { piece?.isAnswer == true }

    /// The host attached, and has applied everything below `next`. An answer it did not apply goes,
    /// since what asked is below the attach's `to`. The host never took its number, which the next
    /// piece has; typing keeps its own.
    mutating func attached(next: UInt64) throws(ConnectionError) {
        try hostExpects(next)
        if sendsAnswer { piece = nil }
    }

    /// The host applied everything below `next`. It cannot expect a number it already applied,
    /// which would then carry other bytes.
    mutating func hostExpects(_ next: UInt64) throws(ConnectionError) {
        guard next < terminalNumberLimit else { throw .unexpectedMessage("too large an input number") }
        guard next >= nextSeq else { throw .unexpectedMessage("an input number already used") }
        if let piece, piece.seq < next { self.piece = nil }
        nextSeq = next
    }
}
