import Foundation

/// What was typed and the host has not yet applied. One piece is with the host at a time, and
/// stays here until the host says it applied it. A number, once given, always carries the same
/// bytes, so a resend never types twice.
struct TerminalInputQueue {
    struct Piece: Equatable {
        let seq: UInt64
        let bytes: TerminalBytes
    }

    /// Bytes without a number yet, typed by the person or answered by the terminal itself.
    private struct Run {
        var bytes: TerminalBytes
        let isAnswer: Bool
    }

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
        if let last = unsent.last, last.isAnswer == isAnswer {
            unsent[unsent.count - 1].bytes = TerminalBytes(last.bytes.data + bytes)
        } else {
            unsent.append(Run(bytes: TerminalBytes(bytes), isAnswer: isAnswer))
        }
    }

    /// Lets go of what has no number yet. A piece that has one stays, for its exact resend.
    mutating func dropUnnumbered() {
        unsent = []
    }

    /// Lets go of the answers that have no number yet: what asked has moved on.
    mutating func dropAnswers() {
        let typed = unsent.filter { !$0.isAnswer }
        unsent = []
        for run in typed { add(run.bytes.data, isAnswer: false) }
    }

    /// The piece to send, the same one until the host has applied it; nil when there is nothing.
    mutating func next() -> Piece? {
        if piece == nil, !unsent.isEmpty {
            var bytes = Data()
            while bytes.count < Self.pieceLimit, let run = unsent.first {
                let taken = run.bytes.data.prefix(Self.pieceLimit - bytes.count)
                bytes += taken
                if taken.count == run.bytes.data.count {
                    unsent.removeFirst()
                } else {
                    unsent[0].bytes = TerminalBytes(Data(run.bytes.data.dropFirst(taken.count)))
                }
            }
            piece = Piece(seq: nextSeq, bytes: TerminalBytes(bytes))
        }
        return piece
    }

    /// The host answered a piece, and expects `next`.
    mutating func applied(_ piece: Piece, next: UInt64) throws(ConnectionError) {
        guard next == piece.seq + 1 else { throw .unexpectedMessage("the reply to terminal_input") }
        try hostExpects(next)
    }

    /// The host applied everything below `next`. It cannot expect a number it already applied,
    /// which would then carry other bytes.
    mutating func hostExpects(_ next: UInt64) throws(ConnectionError) {
        guard next < 1 << 53 else { throw .unexpectedMessage("too large an input number") }
        guard next >= nextSeq else { throw .unexpectedMessage("an input number already used") }
        if let piece, piece.seq < next { self.piece = nil }
        nextSeq = next
    }
}
