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
        /// Typing waits until `reattach()`, so a refusal never becomes a loop.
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
        /// The host allows no terminal from this network, in its words. A new connection, such as
        /// one over the VPN, tries again by itself.
        case networkNotAllowed(String)
    }

    public enum Ending: Equatable, Sendable {
        case closed(TerminalEndReason, exitStatus: Int? = nil)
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
    private var paused: (id: UUID, continuation: CheckedContinuation<Void, Never>)?
    private var isClosing = false
    private var hasEnded = false

    /// This session's hold on one link. It is replaced by each attach, even on the same link.
    private final class Attachment {
        let link: HostSession
        let inbox: TerminalInbox
        var size: TerminalSize
        /// Each attach sets it to its `from`.
        var acked: UInt64
        var isSendingInput = false
        var isSendingAck = false
        var isSendingSize = false
        /// The host refused input, so none is sent until the next attach.
        var refusesInput = false
        /// Given up for another attach, on a link that still stands.
        var isReplaced = false

        init(link: HostSession, inbox: TerminalInbox, size: TerminalSize, from: UInt64) {
            self.link = link
            self.inbox = inbox
            self.size = size
            acked = from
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
            let nonce = try await nonceToSign(on: link)
            let message = TerminalSignature.message(action: .open, nonce: nonce.data, hostID: link.hostID, deviceID: link.deviceID)
            let signature = TerminalBytes(try await signer.sign(message))
            let command = TerminalOpenCommand(nonce: nonce, signature: signature, cols: size.cols, rows: size.rows)
            guard case .opened(let opened) = try await link.terminalRequest(command) else { throw TerminalError.faceIDNeeded }
            let session = TerminalSession(id: opened.terminalID, received: 0, connection: connection, signer: signer, size: size)
            let attachment = Attachment(link: link, inbox: inbox, size: size, from: 0)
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

    /// Types `bytes`. They are kept until the host has applied them, across drops. Throws, taking
    /// none of them, while too much waits already.
    public func send(_ bytes: Data) throws(TerminalError) {
        guard !hasEnded else { return }
        try input.append(bytes)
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
        paused?.continuation.resume()
        paused = nil
        if let attachment, attachment.refusesInput {
            attachment.isReplaced = true
            attachment.inbox.stop()
        }
    }

    /// Ends the shell. Its last output and `ended` follow. Throws when the host cannot be asked.
    public func close() async throws {
        guard !hasEnded else { return }
        do {
            _ = try await connection.terminalLink().terminalRequest(TerminalCloseCommand(terminalID: id))
        } catch {
            // An attached session is told by its own message. Off the host, it may be long gone.
            if attachment == nil, case .commandFailed? = error as? ConnectionError,
               let link = try? await connection.terminalLink() {
                _ = await endIfGone(on: link)
                if hasEnded { return }
            }
            throw error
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
            for await case .message(let message) in attachment.inbox.items where message.terminalID == id {
                receive(message)
            }
            self.attachment = nil
            if isClosing {
                end(.closed(.closed))
            } else if !attachment.isReplaced {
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
            guard let (attached, size) = try await reply(toAttachOn: link, inbox: inbox, askedFaceID: &askedFaceID), !hasEnded else {
                return inbox.stop()
            }
            try input.hostExpects(attached.nextInput)
            resumeToken = attached.resumeToken
            skip(to: attached.from)
            begin(Attachment(link: link, inbox: inbox, size: size, from: attached.from))
        } catch {
            inbox.stop()
            await recover(from: error, on: link, askedFaceID: askedFaceID)
        }
    }

    /// After an attach that did not: waits for the next connection, pauses or ends.
    private func recover(from error: any Error, on link: HostSession, askedFaceID: Bool) async {
        let failure = error as? ConnectionError
        if failure == .terminalNotOffered { return end(.connectionStopped(.terminalNotOffered)) }
        if failure?.isLost == true {
            droppedLink = link
            if askedFaceID { await pause(.faceIDNeeded) }
            return
        }
        if case .commandFailed(let words) = failure {
            // What the host refused for, its status says; its words are only for the person.
            let status = await endIfGone(on: link)
            if status?.networkAllowed == false {
                await pause(.networkNotAllowed(words), untilAnotherLinkThan: link)
            } else {
                await pause(.refused(words))
            }
        } else if error as? TerminalError == .networkNotAllowed {
            await pause(.networkNotAllowed(error.localizedDescription), untilAnotherLinkThan: link)
        } else if askedFaceID, failure == nil {
            await pause(.faceIDNeeded)
        } else {
            await pause(.refused(error.localizedDescription))
        }
    }

    /// Attaches with the resume token, or with a signature when there is none or it is refused.
    /// Nil when the answer was that the session ended, which then is its ending.
    private func reply(
        toAttachOn link: HostSession, inbox: TerminalInbox, askedFaceID: inout Bool
    ) async throws -> (TerminalAttachCommand.Attached, TerminalSize)? {
        if let resumeToken {
            let (reply, size) = try await attach(.token(resumeToken), on: link, inbox: inbox)
            switch reply {
            case .attached(let attached): return (attached, size)
            case .ended(let end): return finish(end)
            case .faceIDNeeded: self.resumeToken = nil
            }
        }
        guard !hasEnded else { return nil }
        let nonce = try await Self.nonceToSign(on: link)
        guard !hasEnded else { return nil }
        eventSink.yield(.askingFaceID)
        askedFaceID = true
        let message = TerminalSignature.message(action: .attach, nonce: nonce.data, hostID: link.hostID, deviceID: link.deviceID, terminalID: id)
        let signature = TerminalBytes(try await signer.sign(message))
        guard !hasEnded else { return nil }
        let (reply, size) = try await attach(.signature(signature, nonce: nonce), on: link, inbox: inbox)
        switch reply {
        case .attached(let attached): return (attached, size)
        case .ended(let end): return finish(end)
        case .faceIDNeeded: throw TerminalError.faceIDNeeded
        }
    }

    /// Sends one attach. Output before its reply belongs to an earlier attachment on this link and
    /// is passed over; an ending before it counts, unless the reply is that it attached.
    private func attach(
        _ proof: TerminalAttachCommand.Proof, on link: HostSession, inbox: TerminalInbox
    ) async throws -> (TerminalAttachCommand.Reply, TerminalSize) {
        let size = size
        let result: Result<TerminalAttachCommand.Reply, ConnectionError>
        do throws(ConnectionError) {
            let command = TerminalAttachCommand(terminalID: id, from: received, size: size, proof: proof)
            result = .success(try await link.terminalRequest(command, marking: inbox))
        } catch {
            result = .failure(error)
        }
        let endedBefore = await inbox.skipToReply(of: id)
        if let endedBefore {
            if case .success(.attached) = result {} else { return (.ended(endedBefore), size) }
        }
        return (try result.get(), size)
    }

    private func finish(_ end: TerminalEnd) -> (TerminalAttachCommand.Attached, TerminalSize)? {
        self.end(.closed(end.reason, exitStatus: end.exitStatus))
        return nil
    }

    /// A nonce, once the host says this network may use terminals, so Face ID is never asked for
    /// nothing.
    private static func nonceToSign(on link: HostSession) async throws -> TerminalBytes {
        let nonce = try await link.terminalRequest(TerminalNonceCommand()).nonce
        guard try await link.terminalRequest(TerminalStatusCommand()).networkAllowed else { throw TerminalError.networkNotAllowed }
        return nonce
    }

    /// Ends this session when the host no longer has it, such as when its ending was lost with a
    /// connection. From a network not allowed it waits: an attach may still tell the reason. Returns
    /// the status, nil when it could not be had.
    private func endIfGone(on link: HostSession) async -> TerminalStatus? {
        guard let status = try? await link.terminalRequest(TerminalStatusCommand()) else { return nil }
        if status.networkAllowed, !status.sessions.contains(where: { $0.terminalID == id }) {
            end(.closed(status.enabled ? .unknown : .revoked))
        }
        return status
    }

    /// Waits for `reattach()` or, given a link, also for the connection that follows it.
    private func pause(_ reason: Pause, untilAnotherLinkThan link: HostSession? = nil) async {
        guard !hasEnded else { return }
        let pauseID = UUID()
        await withCheckedContinuation { continuation in
            paused = (pauseID, continuation)
            eventSink.yield(.paused(reason))
            guard let link else { return }
            Task {
                _ = try? await connection.terminalLink(after: link)
                if paused?.id == pauseID { reattach() }
            }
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
            end(.closed(closed.end.reason, exitStatus: closed.end.exitStatus))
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

    /// Sends what waits, one piece at a time: the host takes only the next in order. The same
    /// piece goes again, after a growing pause, while the host has no room for it.
    private func sendInput() {
        guard let attachment, !attachment.isSendingInput, !attachment.refusesInput else { return }
        attachment.isSendingInput = true
        Task {
            defer { attachment.isSendingInput = false }
            var delay = Self.firstRetry
            while self.attachment === attachment, let piece = input.next() {
                do {
                    let reply = try await attachment.link.terminalRequest(
                        TerminalInputCommand(terminalID: id, seq: piece.seq, bytes: piece.bytes))
                    guard self.attachment === attachment else { return }
                    if reply.nextInput > piece.seq {
                        try input.hostExpects(reply.nextInput)
                        delay = Self.firstRetry
                    } else if reply.full {
                        try await Task.sleep(for: delay)
                        delay = min(delay * 2, Self.longestRetry)
                    } else {
                        throw ConnectionError.unexpectedMessage("the reply to terminal_input")
                    }
                } catch {
                    if (error as? ConnectionError)?.isLost != true { stopInput(on: attachment, refusedWith: error) }
                    return
                }
            }
        }
    }

    private static let firstRetry = Duration.milliseconds(100)
    private static let longestRetry = Duration.seconds(1)

    /// The host refused input. If the session ended, its message follows and is still read.
    private func stopInput(on attachment: Attachment, refusedWith error: any Error) {
        guard self.attachment === attachment else { return }
        attachment.refusesInput = true
        eventSink.yield(.paused(.refused(error.localizedDescription)))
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
