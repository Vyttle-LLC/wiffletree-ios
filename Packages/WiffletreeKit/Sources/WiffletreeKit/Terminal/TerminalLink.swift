import Foundation

/// One connection to a host that offers terminals, from when it opened until it drops. Nonces and
/// attachments belong to it, so a terminal never mixes it with the connection that follows.
public protocol TerminalLink: AnyObject, Sendable {
    nonisolated var hostID: KeyID { get }
    nonisolated var deviceID: KeyID { get }
    func request<Command: HostCommand>(_ command: Command) async throws -> Command.Reply
    /// Yields every terminal message from now on, and finishes when the connection drops.
    func deliverTerminalMessages(to sink: AsyncStream<TerminalMessage>.Continuation) async
}

extension HostConnection {
    public func terminalLink() async throws -> any TerminalLink {
        throw ConnectionError.terminalNotOffered
    }

    public func terminalLink(after dropped: (any TerminalLink)?) async throws -> any TerminalLink {
        try await terminalLink()
    }
}

/// A link's terminal messages, kept from before the command that starts them is sent.
struct TerminalInbox {
    let messages: AsyncStream<TerminalMessage>
    private let sink: AsyncStream<TerminalMessage>.Continuation

    init(on link: any TerminalLink) async {
        (messages, sink) = AsyncStream.makeStream()
        await link.deliverTerminalMessages(to: sink)
    }

    /// Takes no more messages; those that came are still read.
    func stop() {
        sink.finish()
    }
}
