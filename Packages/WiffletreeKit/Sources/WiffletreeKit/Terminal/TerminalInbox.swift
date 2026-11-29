import Synchronization

/// One terminal's messages on a link, kept from before the command that starts them is sent.
struct TerminalInbox {
    enum Item: Sendable {
        case message(TerminalMessage)
        /// The reply to the command sent with this inbox came here among the messages.
        case reply
        /// The attachment that reads this inbox is given up. What comes after is for the next.
        case replaced
    }

    let items: AsyncStream<Item>
    let sink: AsyncStream<Item>.Continuation
    private let filter: Filter

    private final class Filter: Sendable {
        let terminalID: Mutex<String?>

        init(_ terminalID: String?) {
            self.terminalID = Mutex(terminalID)
        }
    }

    /// Without an id, for a terminal not yet open, it takes every terminal's until `limit(to:)`.
    init(on link: HostSession, of terminalID: String?) async {
        (items, sink) = AsyncStream.makeStream()
        filter = Filter(terminalID)
        await link.deliverTerminalMessages(to: self)
    }

    /// Takes only this terminal's messages from now on: another's, drawn and acknowledged by its
    /// own session, would pile up here without limit while nothing reads.
    func limit(to terminalID: String) {
        filter.terminalID.withLock { $0 = terminalID }
    }

    func deliver(_ message: TerminalMessage) {
        let terminalID = filter.terminalID.withLock { $0 }
        if terminalID == nil || terminalID == message.terminalID { sink.yield(.message(message)) }
    }

    /// What was passed over: how the terminal ended, if that came, and where its output ends.
    struct Skipped {
        var end: TerminalEnd?
        var outputEnd: UInt64 = 0
    }

    /// Passes over what came before the reply, output of an earlier attachment. Once stopped, or
    /// its link dropped, all that is left.
    func skipToReply(of terminalID: String) async -> Skipped {
        var skipped = Skipped()
        for await item in items {
            switch item {
            case .reply: return skipped
            case .message(.closed(let closed)) where closed.terminalID == terminalID: skipped.end = closed.end
            case .message(.output(let output)) where output.terminalID == terminalID:
                skipped.outputEnd = Swift.max(skipped.outputEnd, output.output.end)
            case .message, .replaced: break
            }
        }
        return skipped
    }

    /// Takes no more messages; those that came are still read.
    func stop() {
        sink.finish()
    }
}
