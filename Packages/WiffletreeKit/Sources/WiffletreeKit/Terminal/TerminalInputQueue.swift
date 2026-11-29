import Foundation

/// What was typed and the host has not yet applied. One piece is with the host at a time, and
/// stays here until the host says it applied it. A number, once given, always carries the same
/// bytes, so a resend never types twice.
struct TerminalInputQueue {
    struct Piece: Equatable {
        let seq: UInt64
        let bytes: TerminalBytes
    }

    /// The most one command may carry.
    static let pieceLimit = 64 * 1024
    /// The most that may wait, the piece with the host included.
    static let limit = 1024 * 1024

    private var piece: Piece?
    private var unsent = TerminalBytes(Data())
    private var nextSeq: UInt64 = 1

    var isEmpty: Bool { piece == nil && unsent.data.isEmpty }

    /// Takes all of `bytes`, or none of it when too much waits already.
    mutating func append(_ bytes: Data) throws(TerminalError) {
        let waiting = unsent.data.count + (piece?.bytes.data.count ?? 0)
        guard waiting + bytes.count <= Self.limit else { throw .inputFull }
        unsent = TerminalBytes(unsent.data + bytes)
    }

    /// Lets go of what has no number yet. A piece that has one stays, for its exact resend.
    mutating func dropUnnumbered() {
        unsent = TerminalBytes(Data())
    }

    /// The piece to send, the same one until the host has applied it; nil when there is nothing.
    mutating func next() -> Piece? {
        if piece == nil, !unsent.data.isEmpty {
            piece = Piece(seq: nextSeq, bytes: TerminalBytes(Data(unsent.data.prefix(Self.pieceLimit))))
            unsent = TerminalBytes(Data(unsent.data.dropFirst(Self.pieceLimit)))
        }
        return piece
    }

    /// The host applied everything below `next`. It cannot expect a number it already applied,
    /// which would then carry other bytes.
    mutating func hostExpects(_ next: UInt64) throws(ConnectionError) {
        guard next >= nextSeq else { throw .unexpectedMessage("an input number already used") }
        if let piece, piece.seq < next { self.piece = nil }
        nextSeq = next
    }
}
