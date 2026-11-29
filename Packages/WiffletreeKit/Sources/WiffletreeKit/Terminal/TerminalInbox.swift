import Synchronization

/// One terminal's messages on a link, kept from before the command that starts them is sent. It
/// holds a bounded amount of what nothing has read, and always the terminal's ending.
struct TerminalInbox {
    enum Item: Sendable {
        case message(TerminalMessage)
        /// The reply to the command sent with this inbox came here among the messages.
        case reply
        /// The attachment that reads this inbox is given up. What comes after is for the next.
        case replaced
    }

    /// More than a replay of the host's whole ring and its window after that, so a host that keeps
    /// to them never reaches it.
    static let limit = 2 * 1024 * 1024
    /// What a message takes beyond its bytes, so empty ones add up too.
    private static let overhead = 64

    let items: AsyncStream<Item>
    let sink: AsyncStream<Item>.Continuation
    private let state: State

    private final class State: Sendable {
        struct Held {
            var terminalID: String?
            var bytes = 0
            var messages = 0
            var endCame = false
            /// Where the output that found no room ends.
            var droppedEnd: UInt64?
        }

        let held: Mutex<Held>

        init(_ terminalID: String?) {
            held = Mutex(Held(terminalID: terminalID))
        }
    }

    /// Without an id, for a terminal not yet open, it takes every terminal's until `limit(to:)`.
    init(on link: HostSession, of terminalID: String?) async {
        (items, sink) = AsyncStream.makeStream()
        state = State(terminalID)
        await link.deliverTerminalMessages(to: self)
    }

    /// What it holds that nothing has read.
    var held: (bytes: Int, messages: Int) { state.held.withLock { ($0.bytes, $0.messages) } }

    /// Takes only this terminal's messages from now on: another's, drawn and acknowledged by its
    /// own session, would use up the room here while nothing reads.
    func limit(to terminalID: String) {
        state.held.withLock { $0.terminalID = terminalID }
    }

    func deliver(_ message: TerminalMessage) {
        let isTaken = state.held.withLock { held in
            if let terminalID = held.terminalID, terminalID != message.terminalID { return false }
            let cost = Self.cost(of: message)
            switch message {
            case .closed where held.terminalID != nil:
                // The first ends it, whatever else waits; more would say nothing.
                guard !held.endCame else { return false }
                held.endCame = true
            case .output(let output):
                guard held.bytes + cost <= Self.limit else {
                    if held.terminalID != nil { held.droppedEnd = max(held.droppedEnd ?? 0, output.output.end) }
                    return false
                }
            case .closed:
                guard held.bytes + cost <= Self.limit else { return false }
            }
            held.bytes += cost
            held.messages += 1
            return true
        }
        if isTaken { sink.yield(.message(message)) }
    }

    /// The reply to the command sent with this inbox came here. An ending before it was an earlier
    /// attachment's, so the next is heard too.
    func markReply() {
        state.held.withLock { $0.endCame = false }
        sink.yield(.reply)
    }

    /// Whoever takes an item from `items` says so, which makes room.
    func took(_ item: Item) {
        guard case .message(let message) = item else { return }
        state.held.withLock { held in
            held.bytes -= Self.cost(of: message)
            held.messages -= 1
        }
    }

    /// Where output that found no room ends, told once.
    func takeDroppedEnd() -> UInt64? {
        state.held.withLock { held in
            defer { held.droppedEnd = nil }
            return held.droppedEnd
        }
    }

    private static func cost(of message: TerminalMessage) -> Int {
        switch message {
        case .output(let output): output.bytes.data.count + overhead
        case .closed: overhead
        }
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
        loop: for await item in items {
            took(item)
            switch item {
            case .reply: break loop
            case .message(.closed(let closed)) where closed.terminalID == terminalID: skipped.end = closed.end
            case .message(.output(let output)) where output.terminalID == terminalID:
                skipped.outputEnd = Swift.max(skipped.outputEnd, output.output.end)
            case .message, .replaced: break
            }
        }
        if let dropped = takeDroppedEnd() { skipped.outputEnd = Swift.max(skipped.outputEnd, dropped) }
        return skipped
    }

    /// Takes no more messages; those that came are still read.
    func stop() {
        sink.finish()
    }
}
