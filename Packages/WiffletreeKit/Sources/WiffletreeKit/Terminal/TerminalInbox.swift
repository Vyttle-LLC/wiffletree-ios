/// A link's terminal messages, kept from before the command that starts them is sent.
struct TerminalInbox {
    enum Item: Sendable {
        case message(TerminalMessage)
        /// The reply to the command sent with this inbox came here among the messages.
        case reply
    }

    let items: AsyncStream<Item>
    let sink: AsyncStream<Item>.Continuation

    init(on link: HostSession) async {
        (items, sink) = AsyncStream.makeStream()
        await link.deliverTerminalMessages(to: sink)
    }

    /// Passes over what came before the reply, output of an earlier attachment, and returns how
    /// the terminal ended if that came too.
    func skipToReply(of terminalID: String) async -> TerminalEnd? {
        var end: TerminalEnd?
        for await item in items {
            switch item {
            case .reply: return end
            case .message(.closed(let closed)) where closed.terminalID == terminalID: end = closed.end
            case .message: break
            }
        }
        return end
    }

    /// Takes no more messages; those that came are still read.
    func stop() {
        sink.finish()
    }
}
