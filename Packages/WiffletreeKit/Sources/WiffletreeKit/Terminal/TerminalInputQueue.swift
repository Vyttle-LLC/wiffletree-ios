import Foundation

/// What was typed and the host has not yet applied. One piece is with the host at a time, and
/// stays here until the host says it applied it, so a resend keeps its number.
struct TerminalInputQueue {
    struct Piece: Equatable {
        var seq: UInt64
        let bytes: TerminalBytes
    }

    /// The most one command may carry.
    static let pieceLimit = 64 * 1024

    private var piece: Piece?
    private var unsent = TerminalBytes(Data())
    private var nextSeq: UInt64 = 1

    mutating func append(_ bytes: Data) {
        unsent = TerminalBytes(unsent.data + bytes)
    }

    /// The piece to send, the same one until the host has applied it; nil when there is nothing.
    mutating func next() -> Piece? {
        if piece == nil, !unsent.data.isEmpty {
            piece = Piece(seq: nextSeq, bytes: TerminalBytes(Data(unsent.data.prefix(Self.pieceLimit))))
            unsent = TerminalBytes(Data(unsent.data.dropFirst(Self.pieceLimit)))
        }
        return piece
    }

    /// The host applied everything below `next`.
    mutating func hostExpects(_ next: UInt64) {
        if let piece, piece.seq < next { self.piece = nil }
        piece?.seq = next
        nextSeq = next
    }
}
