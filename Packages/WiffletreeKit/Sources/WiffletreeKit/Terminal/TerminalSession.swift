import Foundation

/// A shell on the host, as a screen drives it. It stays the same shell while the connection drops
/// and comes back: it attaches again by itself, sends on what the host has not applied, and
/// continues the output where it stopped. Keep it for as long as the shell is wanted, whether or
/// not its screen shows.
///
/// The resume token, what was typed and what was shown are only ever in memory.
public actor TerminalSession {
    public enum Event: Equatable, Sendable {
        /// Attached: what is typed reaches the shell.
        case attached
        /// Off the host, and attaching again once it is back.
        case reattaching
        /// The signer is being asked for Face ID.
        case askingFaceID
        /// Off the host until `reattach()`, so a refusal never becomes a loop.
        case paused(Pause)
        /// The next bytes to show, continuing where the last ended or after `lost`.
        case output(TerminalOutput)
        /// So many bytes of output are gone and will not come.
        case lost(UInt64)
        /// The last event. It comes once.
        case ended(Ending)
    }

    public enum Pause: Equatable, Sendable {
        /// Face ID failed, was cancelled or was not accepted, or the connection dropped meanwhile.
        case faceIDNeeded
        /// The host refused, in its words.
        case refused(String)
    }

    public enum Ending: Equatable, Sendable {
        case closed(TerminalEndReason,exitStatus: Int? = nil)
        /// The connection stopped for good. The shell may live on until the host's away limit.
        case connectionStopped(ConnectionError)
    }

    public nonisolated let id: String
    public nonisolated let events: AsyncStream<Event>
    private let eventSink: AsyncStream<Event>.Continuation
    private let connection: RemoteHostConnection
    private let signer: any TerminalSigner
    private var size: TerminalSize
    private var resumeToken: TerminalBytes?
    private var input = TerminalInputQueue()
    /// The offset the next output starts at.
    private var received: UInt64
    private var drawn: UInt64 = 0
    private var attachment: Attachment?
    private var droppedLink: HostSession?
    private var paused: CheckedContinuation<Void, Never>?
    private var isClosing = false
    private var hasEnded = false

    /// This session's hold on one link. It is replaced by each attach, even on the same link.
    private final class Attachment {
        let link: HostSession
        let inbox: TerminalInbox
        var size: TerminalSize
        var acked: UInt64 = 0
        var isSendingInput = false
        var isSendingAck = false
        var isSendingSize = false
        /// Why the host takes no more input, when it refused some.
        var refusal: String?

        init(link: HostSession, inbox: TerminalInbox, size: TerminalSize) {
            self.link = link
            self.inbox = inbox
            self.size = size
        }
    }

    private init(id: String, received: UInt64, connection: RemoteHostConnection, signer: any TerminalSigner, size: TerminalSize) {
        self.id = id
        self.received = received
        self.connection = connection
        self.signer = signer
        self.size = size
        (events, eventSink) = AsyncStream.makeStream()
    }

    /// Opens a new shell, asking the signer once. Throws the signer's error, or the host's refusal.
    static func open(on connection: RemoteHostConnection, signer: any TerminalSigner, size: TerminalSize) async throws -> TerminalSession {
        let link = try await connection.terminalLink()
        let inbox = await TerminalInbox(on: link)
        do {
            let nonce = try await link.terminalRequest(TerminalNonceCommand()).nonce
            let message = TerminalSignature.message(action: .open, nonce: nonce.data, hostID: link.hostID, deviceID: link.deviceID)
            let signature = TerminalBytes(try await signer.sign(message))
            let opened = try await link.terminalRequest(TerminalOpenCommand(nonce: nonce, signature: signature, cols: size.cols, rows: size.rows))
            let session = TerminalSession(id: opened.terminalID, received: 0, connection: connection, signer: signer, size: size)
            let attachment = Attachment(link: link, inbox: inbox, size: size)
            await session.start(attachment, resumeToken: opened.resumeToken)
            return session
        } catch {
            inbox.stop()
            throw error
        }
    }

    /// A shell this device left open, such as one `terminal_status` names after the app was
    /// killed. It attaches once connected, asking the signer, and shows what the host still has.
    static func attach(to id: String, on connection: RemoteHostConnection, signer: any TerminalSigner, size: TerminalSize) -> TerminalSession {
        let session = TerminalSession(id: id, received: 0, connection: connection, signer: signer, size: size)
        Task { await session.run() }
        return session
    }

    // MARK: - What the screen does

    /// Types `bytes`. They are kept until the host has applied them, across drops.
    public func send(_ bytes: Data) {
        guard !hasEnded else { return }
        input.append(bytes)
        sendInput()
    }

    public func resize(to size: TerminalSize) {
        self.size = size
        sendSize()
    }

    /// The view has drawn the output up to `offset`, an output's `end`.
    public func drew(upTo offset: UInt64) {
        drawn = max(drawn, min(offset, received))
        sendAck()
    }

    /// Attaches again after a pause.
    public func reattach() {
        paused?.resume()
        paused = nil
    }

    /// Ends the shell. Its last output and `ended` follow. Throws when the host cannot be asked.
    public func close() async throws {
        guard !hasEnded else { return }
        do {
            _ = try await connection.terminalLink().terminalRequest(TerminalCloseCommand(terminalID: id))
        } catch let error as ConnectionError where error == TerminalRefusal.ended {
            // Its own message says why, when this session is attached to hear it.
            if attachment == nil { end(.closed(.unknown)) }
            return
        }
        isClosing = true
        if attachment == nil { end(.closed(.closed)) }
    }

    // MARK: - Attaching

    private func start(_ attachment: Attachment, resumeToken: TerminalBytes) {
        self.resumeToken = resumeToken
        begin(attachment)
        Task { await run() }
    }

    private func begin(_ attachment: Attachment) {
        self.attachment = attachment
        eventSink.yield(.attached)
        sendInput()
        sendAck()
        sendSize()
    }

    /// Reads each attachment's messages until it drops, then attaches again, until the end.
    private func run() async {
        if attachment == nil { await attach() }
        while !hasEnded {
            guard let attachment else {
                await attach()
                continue
            }
            for await message in attachment.inbox.messages where message.terminalID == id {
                receive(message)
            }
            self.attachment = nil
            if isClosing {
                end(.closed(.closed))
            } else if let refusal = attachment.refusal {
                await pause(.refused(refusal))
            } else {
                droppedLink = attachment.link
            }
        }
    }

    /// Tries to attach once the host is connected, with the token, then at most one signature.
    /// Leaves `attachment` nil when it dropped, paused or ended.
    private func attach() async {
        guard !hasEnded else { return }
        eventSink.yield(.reattaching)
        let link: HostSession
        do {
            link = try await connection.terminalLink(after: droppedLink)
        } catch {
            return end(.connectionStopped(error as? ConnectionError ?? .closed))
        }
        let inbox = await TerminalInbox(on: link)
        var askedFaceID = false
        do {
            let (reply, size) = try await reply(toAttachOn: link, askedFaceID: &askedFaceID)
            guard !hasEnded else { return inbox.stop() }
            resumeToken = reply.resumeToken
            input.hostExpects(reply.nextInput)
            skip(to: reply.from)
            begin(Attachment(link: link, inbox: inbox, size: size))
        } catch let error as ConnectionError where error == TerminalRefusal.ended {
            end(.closed(await lastReason(from: inbox, on: link)))
        } catch {
            inbox.stop()
            let failure = error as? ConnectionError
            let dropped = failure?.isLost == true
            if dropped { droppedLink = link }
            if failure == .terminalNotOffered {
                end(.connectionStopped(.terminalNotOffered))
            } else if case .commandFailed(let words) = failure, failure != TerminalRefusal.faceIDNeeded {
                await pause(.refused(words))
            } else if askedFaceID {
                await pause(.faceIDNeeded)
            } else if !dropped {
                await pause(.refused(error.localizedDescription))
            }
        }
    }

    /// Attaches with the resume token, or with a signature when there is none or it is refused.
    private func reply(toAttachOn link: HostSession, askedFaceID: inout Bool) async throws -> (TerminalAttachCommand.Reply, TerminalSize) {
        func attach(_ proof: TerminalAttachCommand.Proof) async throws -> (TerminalAttachCommand.Reply, TerminalSize) {
            let size = size
            return (try await link.terminalRequest(TerminalAttachCommand(terminalID: id, from: received, size: size, proof: proof)), size)
        }
        if let resumeToken {
            do {
                return try await attach(.token(resumeToken))
            } catch let error as ConnectionError where error == TerminalRefusal.faceIDNeeded {
                self.resumeToken = nil
            }
        }
        let nonce = try await link.terminalRequest(TerminalNonceCommand()).nonce
        eventSink.yield(.askingFaceID)
        askedFaceID = true
        let message = TerminalSignature.message(action: .attach, nonce: nonce.data, hostID: link.hostID, deviceID: link.deviceID, terminalID: id)
        let signature = TerminalBytes(try await signer.sign(message))
        return try await attach(.signature(signature, nonce: nonce))
    }

    /// Why the session ended, for a host that answered it has. The reason comes before the reply
    /// to a later `ping`, if the host still remembers it.
    private func lastReason(from inbox: TerminalInbox, on link: HostSession) async -> TerminalEndReason {
        _ = try? await link.request(PingCommand())
        inbox.stop()
        for await case .closed(let closed) in inbox.messages where closed.terminalID == id {
            return closed.reason
        }
        return .unknown
    }

    private func pause(_ reason: Pause) async {
        guard !hasEnded else { return }
        await withCheckedContinuation { continuation in
            paused = continuation
            eventSink.yield(.paused(reason))
        }
    }

    // MARK: - From the host

    private func receive(_ message: TerminalMessage) {
        guard !hasEnded else { return }
        switch message {
        case .output(let message):
            let output = message.output
            skip(to: output.offset)
            let fresh = output.bytes.data.dropFirst(Int(clamping: received - output.offset))
            guard !fresh.isEmpty else { return }
            eventSink.yield(.output(TerminalOutput(offset: received, bytes: TerminalBytes(Data(fresh)))))
            received = output.end
        case .closed(let closed):
            end(.closed(closed.reason, exitStatus: closed.exitStatus))
        }
    }

    /// Output continues at `offset`; what is missing before it was lost.
    private func skip(to offset: UInt64) {
        guard offset > received else { return }
        eventSink.yield(.lost(offset - received))
        received = offset
    }

    private func end(_ ending: Ending) {
        guard !hasEnded else { return }
        hasEnded = true
        attachment?.inbox.stop()
        attachment = nil
        resumeToken = nil
        input = TerminalInputQueue()
        eventSink.yield(.ended(ending))
        eventSink.finish()
        reattach()
    }

    // MARK: - To the host

    /// Sends what waits, one piece at a time: the host takes only the next in order.
    private func sendInput() {
        guard let attachment, !attachment.isSendingInput, attachment.refusal == nil else { return }
        attachment.isSendingInput = true
        Task {
            defer { attachment.isSendingInput = false }
            while self.attachment === attachment, let piece = input.next() {
                do {
                    let reply = try await attachment.link.terminalRequest(
                        TerminalInputCommand(terminalID: id, seq: piece.seq, bytes: piece.bytes))
                    guard self.attachment === attachment else { return }
                    guard reply.nextInput > piece.seq else { throw ConnectionError.unexpectedMessage("the reply to terminal_input") }
                    input.hostExpects(reply.nextInput)
                } catch {
                    if (error as? ConnectionError)?.isLost != true { await stop(attachment, refusedWith: error) }
                    return
                }
            }
        }
    }

    /// The host refused input: end if it says why, else pause with its words.
    private func stop(_ attachment: Attachment, refusedWith error: any Error) async {
        attachment.refusal = error.localizedDescription
        _ = try? await attachment.link.request(PingCommand())
        attachment.inbox.stop()
    }

    /// Acknowledges what was drawn, the latest only while an earlier one is on its way.
    private func sendAck() {
        guard let attachment, !attachment.isSendingAck else { return }
        attachment.isSendingAck = true
        Task {
            defer { attachment.isSendingAck = false }
            while self.attachment === attachment, attachment.acked < drawn {
                attachment.acked = drawn
                _ = try? await attachment.link.terminalRequest(TerminalAckCommand(terminalID: id, offset: drawn))
            }
        }
    }

    private func sendSize() {
        guard let attachment, !attachment.isSendingSize else { return }
        attachment.isSendingSize = true
        Task {
            defer { attachment.isSendingSize = false }
            while self.attachment === attachment, attachment.size != size {
                attachment.size = size
                _ = try? await attachment.link.terminalRequest(TerminalResizeCommand(terminalID: id, cols: size.cols, rows: size.rows))
            }
        }
    }
}

/// Holds nothing typed, shown or secret in what a log or a dump prints.
extension TerminalSession: CustomStringConvertible, CustomReflectable {
    public nonisolated var description: String { "TerminalSession(\(id))" }
    public nonisolated var customMirror: Mirror { Mirror(self, children: []) }
}
