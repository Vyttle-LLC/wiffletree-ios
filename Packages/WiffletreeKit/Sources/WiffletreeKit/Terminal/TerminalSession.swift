import Foundation

/// A shell on the host, as a screen drives it. It stays the same shell while the connection drops
/// and comes back: it attaches again by itself, sends on what the host has not applied, and
/// continues the output where it stopped. Keep it for as long as the shell is wanted, whether or
/// not its screen shows.
///
/// A screen reads `events` in a task of its own, which may be cancelled when the screen goes away:
/// the events wait, and the next screen's task reads on from the next one. Nothing is given twice,
/// so keep the terminal's screen state with the session, and call `drew(upTo:)` for each output.
/// Unread output counts as undrawn, so the host holds back the rest meanwhile.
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
        /// What waited without a number was let go as Face ID was about to be asked.
        case inputDropped(DroppedInput)
        /// Typing is refused until `reattach()` or, for some pauses, a new connection attaches again.
        case paused(Pause)
        /// The next bytes to show, continuing where the last ended or after `lost`.
        case output(TerminalOutput)
        /// So many bytes of output are gone and will not come.
        case lost(UInt64)
        /// The last event. It comes once.
        case ended(Ending)
    }

    public struct DroppedInput: Equatable, Sendable {
        /// Something of which no part was sent.
        public let typed: Bool
        /// The rest of a paste whose beginning has a number, so it was sent or will be.
        public let restOfPaste: Bool

        public init(typed: Bool, restOfPaste: Bool) {
            self.typed = typed
            self.restOfPaste = restOfPaste
        }
    }

    public enum Pause: Equatable, Sendable {
        /// Face ID failed, was cancelled or was not accepted, or the connection dropped meanwhile.
        case faceIDNeeded
        /// It could not attach or send input. The words to show: the host's own where it refused,
        /// else this app's, as for an answer it could not read.
        case refused(String)
        /// The host allows no terminal from this network. The words to show: the host's own where
        /// it refused, else this app's, when only its status said so. A new connection, such as one
        /// over the VPN, tries again by itself.
        case networkNotAllowed(String)
    }

    public enum Ending: Equatable, Sendable {
        case closed(TerminalEndReason, exitStatus: Int? = nil)
        /// The connection stopped for good. The shell may live on until the host's away limit.
        case connectionStopped(ConnectionError)
    }

    public nonisolated let id: String
    public nonisolated let events = TerminalEvents()
    nonisolated let connection: RemoteHostConnection
    private let sessions: TerminalSessions
    private let stopObserver = UUID()
    /// Nil once ended.
    private var signer: (any TerminalSigner)?
    private var size: TerminalSize
    private var resumeToken: TerminalBytes?
    private var input = TerminalInputQueue()
    /// The offset the next output starts at.
    private var received: UInt64
    /// Where the output the host is known to have sent ends, what was not given to the view included.
    private var seen: UInt64 = 0
    private var drawn: UInt64 = 0
    /// The output given to the view and not yet drawn: where each piece ends and its size.
    private var undrawn: [(end: UInt64, count: Int)] = []
    private var undrawnBytes = 0
    /// Most output held undrawn: a replay of the host's whole ring, and its window after that.
    private static let undrawnLimit = 1024 * 1024 + undrawnRoom
    /// At most this much is left undrawn before output passed over is asked for again.
    private static let undrawnRoom = 256 * 1024
    /// Most pieces held undrawn, for a shell that prints a byte at a time.
    private static let undrawnPieceLimit = 4096
    private var attachment: Attachment?
    private var droppedLink: HostSession?
    /// The inbox of an attach that did not last, on a link that may still be attached: what it
    /// gets is for the next attach, so an ending that comes between them is not missed.
    private var kept: (link: HostSession, inbox: TerminalInbox)?
    private var paused: (id: UUID, continuation: CheckedContinuation<Void, Never>)?
    private var isAskingFaceID = false
    private var isClosing = false
    private var hasEnded = false
    /// How often someone came back to the screen.
    private var returns = 0

    /// This session's hold on one link. It is replaced by each attach, even on the same link.
    private final class Attachment {
        let link: HostSession
        let inbox: TerminalInbox
        var size: TerminalSize
        /// How much the host took as drawn. Each attach sets it to its `from`.
        var acked: UInt64
        var isSendingInput = false
        var sender: Task<Void, Never>?
        var isSendingAck = false
        var isSendingSize = false
        /// The host refused input, so none is sent until the next attach.
        var refusesInput = false
        /// Given up for another attach, on a link that still stands.
        var isReplaced = false
        /// The view fell too far behind to be given its output.
        var passesOver = false
        /// The session's `returns` when its attach began.
        var returns = 0

        init(link: HostSession, inbox: TerminalInbox, size: TerminalSize, from: UInt64) {
            self.link = link
            self.inbox = inbox
            self.size = size
            acked = from
        }
    }

    private init(id: String, received: UInt64, connection: RemoteHostConnection, signer: any TerminalSigner, size: TerminalSize, sessions: TerminalSessions) {
        self.id = id
        self.received = received
        self.sessions = sessions
        self.connection = connection
        self.signer = signer
        self.size = size
    }

    static func open(
        on connection: RemoteHostConnection, signer: any TerminalSigner, size: TerminalSize, in sessions: TerminalSessions
    ) async throws -> TerminalSession {
        let link = try await connection.terminalLink()
        let nonce = try await nonceToSign(on: link)
        let message = TerminalSignature.message(action: .open, nonce: nonce.data, hostID: link.hostID, deviceID: link.deviceID)
        let signature = TerminalBytes(try await signer.sign(message))
        let inbox = await TerminalInbox(on: link, of: nil)
        do {
            let command = TerminalOpenCommand(nonce: nonce, signature: signature, cols: size.cols, rows: size.rows)
            guard case .opened(let opened) = try await link.terminalRequest(command) else { throw TerminalError.faceIDNeeded }
            inbox.limit(to: opened.terminalID)
            let session = TerminalSession(id: opened.terminalID, received: 0, connection: connection, signer: signer, size: size, sessions: sessions)
            sessions.add(session)
            let attachment = Attachment(link: link, inbox: inbox, size: size, from: 0)
            await session.start(attachment, resumeToken: opened.resumeToken)
            return session
        } catch {
            inbox.stop()
            throw error
        }
    }

    static func attach(
        to id: String, on connection: RemoteHostConnection, signer: any TerminalSigner, size: TerminalSize, in sessions: TerminalSessions
    ) -> TerminalSession {
        let session = TerminalSession(id: id, received: 0, connection: connection, signer: signer, size: size, sessions: sessions)
        Task { await session.run() }
        return session
    }

    // MARK: - What the screen does

    /// Types `bytes`. They are kept until the host has applied them, across drops, but for those
    /// not yet with the host when Face ID is asked: whoever comes back did not type them. Throws,
    /// taking none of them, while it is not attached or too much waits already.
    public func send(_ bytes: Data) throws(TerminalError) {
        guard takesInput else { throw .notAttached }
        try input.append(bytes)
        sendInput()
    }

    /// Where the last attach's replay ends: output below it is answered by nothing.
    private(set) var replayEnd: UInt64 = 0

    /// Sends the terminal's own answer to something in `output`, such as a query. Nothing is sent
    /// for a replay, whatever `output` was marked when it was read, nor while not attached.
    public func answer(_ bytes: Data, to output: TerminalOutput) {
        guard takesInput, output.offset >= replayEnd else { return }
        input.appendAnswer(bytes)
        sendInput()
    }

    private var takesInput: Bool {
        guard !hasEnded, let attachment else { return false }
        return !attachment.isReplaced && !attachment.refusesInput
    }

    public func resize(to size: TerminalSize) {
        self.size = size
        sendSize()
    }

    /// The output up to `offset`, an output's `end`, has been applied to the terminal's screen
    /// state: the view's feed has returned, whether or not its pixels were presented.
    public func drew(upTo offset: UInt64) {
        drawn = max(drawn, min(offset, received))
        let done = undrawn.prefix { $0.end <= drawn }
        undrawnBytes -= done.reduce(0) { $0 + $1.count }
        undrawn.removeFirst(done.count)
        sendAck()
        if let attachment, attachment.passesOver, hasRoom { replace(attachment) }
    }

    /// Whether the view has caught up enough to be given what was passed over.
    private var hasRoom: Bool { undrawnBytes <= Self.undrawnRoom && undrawn.count <= Self.undrawnPieceLimit / 4 }

    /// Attaches again after a pause.
    public func reattach() {
        paused?.continuation.resume()
        paused = nil
        if let attachment, attachment.refusesInput { replace(attachment) }
    }

    /// Someone came back to the screen. It is attached to again, on the link it has if that stands,
    /// so that the token or Face ID says who: an attachment from before they left does not.
    public func attachAnew() {
        guard !hasEnded else { return }
        returns += 1
        if let attachment { replace(attachment) }
    }

    /// Whether it is attached, by an attach begun since someone last came back.
    public var isLetIn: Bool { takesInput && attachment?.returns == returns }

    /// Lets go of the shell without ending it: nothing here drives it, or can sign for it, again.
    public func letGo() {
        end(.connectionStopped(.closed))
    }

    /// The view dropped its screen state. What it was given counts as drawn and is not given
    /// again, and the shell is attached to again: what was printed up to then is answered by nothing.
    public func startOver() {
        guard !hasEnded else { return }
        events.dropOutput()
        drew(upTo: received)
        if let attachment { replace(attachment) }
    }

    /// Gives up an attachment whose link still stands, for another attach on it.
    private func replace(_ attachment: Attachment) {
        guard !attachment.isReplaced else { return }
        attachment.isReplaced = true
        attachment.inbox.sink.yield(.replaced)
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
        kept?.inbox.stop()
        kept = nil
        events.yield(.attached)
        sendInput()
        sendAck()
        sendSize()
    }

    /// Reads each attachment's messages until it drops, then attaches again, until the end.
    private func run() async {
        guard !hasEnded else { return }
        connection.observeStop(stopObserver) { [weak self] error in
            Task { await self?.connectionStopped(error) }
        }
        if attachment == nil { await attach() }
        while !hasEnded {
            guard let attachment else {
                await attach()
                continue
            }
            let isReplaced = await read(attachment)
            self.attachment = nil
            // What they answer is below the next attach's `to`.
            input.dropAnswers()
            // On a link that stands, the host may still take an answer after the next attach. Its
            // number is free only once the host has said. Typing is resent as it is, so it can wait.
            if isReplaced, input.sendsAnswer { await attachment.sender?.value }
            if isClosing {
                end(.closed(.closed))
            } else if isReplaced, !hasEnded {
                kept = (attachment.link, attachment.inbox)
            } else {
                droppedLink = attachment.link
            }
        }
    }

    /// Reads its messages until it is given up, and then returns true, or its link drops.
    private func read(_ attachment: Attachment) async -> Bool {
        for await item in attachment.inbox.items {
            attachment.inbox.took(item)
            if let dropped = attachment.inbox.takeDroppedEnd() {
                // As when the view is too far behind: an attach replays it once there is room.
                seen = max(seen, dropped)
                attachment.passesOver = true
                if hasRoom { replace(attachment) }
            }
            switch item {
            case .message(let message) where message.terminalID == id: receive(message)
            case .replaced: return true
            case .message, .reply: break
            }
        }
        return false
    }

    /// Waiting for a person, nothing else would tell. Otherwise what the host sent last is still
    /// read first, and the next attach finds the connection stopped.
    private func connectionStopped(_ error: ConnectionError) async {
        guard paused != nil || isAskingFaceID else { return }
        await endFromKeptInbox()
        end(.connectionStopped(error))
    }

    /// Ends the session if its ending came to an inbox whose link is gone.
    private func endFromKeptInbox() async {
        guard let (_, inbox) = kept else { return }
        kept = nil
        inbox.stop()
        if let end = await skipToReply(in: inbox) { _ = finish(end) }
    }

    private func skipToReply(in inbox: TerminalInbox) async -> TerminalEnd? {
        let skipped = await inbox.skipToReply(of: id)
        seen = max(seen, skipped.outputEnd)
        return skipped.end
    }

    /// Tries to attach once the host is connected, with the token, then at most one signature.
    /// Leaves `attachment` nil when it dropped, paused or ended.
    private func attach() async {
        guard !hasEnded else { return }
        events.yield(.reattaching)
        let returnsBefore = returns
        let link: HostSession
        do {
            link = try await connection.terminalLink(after: droppedLink)
        } catch {
            await endFromKeptInbox()
            return end(.connectionStopped(error as? ConnectionError ?? .closed))
        }
        if kept?.link !== link { await endFromKeptInbox() }
        guard !hasEnded else { return }
        let inbox: TerminalInbox
        if let kept {
            inbox = kept.inbox
        } else {
            inbox = await TerminalInbox(on: link, of: id)
        }
        kept = nil
        var askedFaceID = false
        // What was drawn only grows meanwhile, so the host was asked from here or later.
        let asked = drawn
        do {
            guard let (attached, size) = try await reply(toAttachOn: link, inbox: inbox, askedFaceID: &askedFaceID), !hasEnded else {
                return inbox.stop()
            }
            guard attached.from >= asked else { throw ConnectionError.unexpectedMessage("the reply to terminal_attach") }
            try input.attached(next: attached.nextInput)
            resumeToken = attached.resumeToken
            replayEnd = max(replayEnd, attached.to)
            events.markReplay(below: replayEnd)
            skip(to: attached.from)
            let attachment = Attachment(link: link, inbox: inbox, size: size, from: attached.from)
            attachment.returns = returnsBefore
            begin(attachment)
            // Someone came back meanwhile: what this attach proved was about before.
            if returnsBefore != returns { replace(attachment) }
        } catch {
            if hasEnded { inbox.stop() } else { kept = (link, inbox) }
            await recover(from: error, on: link, askedFaceID: askedFaceID)
        }
    }

    /// After an attach that did not: waits for the next connection, pauses or ends.
    private func recover(from error: any Error, on link: HostSession, askedFaceID: Bool) async {
        let failure = error as? ConnectionError
        if failure == .terminalNotOffered { return end(.connectionStopped(.terminalNotOffered)) }
        if let failure, failure.endsLink {
            droppedLink = link
            if askedFaceID, !failure.isFinal { await pause(.faceIDNeeded) }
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
        guard !hasEnded, let signer else { return nil }
        if let stopped = connection.stopped { throw stopped }
        if let dropped = input.dropUnnumbered() { events.yield(.inputDropped(dropped)) }
        events.yield(.askingFaceID)
        askedFaceID = true
        let message = TerminalSignature.message(action: .attach, nonce: nonce.data, hostID: link.hostID, deviceID: link.deviceID, terminalID: id)
        let signature = TerminalBytes(try await ask(signer, toSign: message))
        guard !hasEnded else { return nil }
        let (reply, size) = try await attach(.signature(signature, nonce: nonce), on: link, inbox: inbox)
        switch reply {
        case .attached(let attached): return (attached, size)
        case .ended(let end): return finish(end)
        case .faceIDNeeded: throw TerminalError.faceIDNeeded
        }
    }

    private func ask(_ signer: any TerminalSigner, toSign message: Data) async throws -> Data {
        isAskingFaceID = true
        defer { isAskingFaceID = false }
        return try await signer.sign(message)
    }

    /// Sends one attach. Output before its reply belongs to an earlier attachment on this link and
    /// is passed over; an ending before it counts, unless the reply is that it attached.
    private func attach(
        _ proof: TerminalAttachCommand.Proof, on link: HostSession, inbox: TerminalInbox
    ) async throws -> (TerminalAttachCommand.Reply, TerminalSize) {
        let size = size
        let result: Result<TerminalAttachCommand.Reply, ConnectionError>
        do throws(ConnectionError) {
            let command = TerminalAttachCommand(terminalID: id, from: drawn, size: size, proof: proof)
            result = .success(try await link.terminalRequest(command, marking: inbox))
        } catch {
            result = .failure(error)
        }
        let endedBefore = await skipToReply(in: inbox)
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
        let pauseID = paused?.id
        let held = kept
        kept = nil
        let status = try? await link.terminalRequest(TerminalStatusCommand(), marking: held?.inbox)
        if let held {
            // Its ending may have come before the status that says it is gone.
            if let end = await skipToReply(in: held.inbox) { _ = finish(end) }
            if hasEnded || attachment != nil || paused?.id != pauseID { held.inbox.stop() } else { kept = held }
        }
        guard let status else { return nil }
        if status.networkAllowed, !status.sessions.contains(where: { $0.terminalID == id }) {
            end(.closed(status.enabled ? .unknown : .revoked))
        }
        return status
    }

    /// Waits for `reattach()` or, given a link, also for the connection that follows it.
    private func pause(_ reason: Pause, untilAnotherLinkThan link: HostSession? = nil) async {
        guard !hasEnded else { return }
        if let stopped = connection.stopped { return end(.connectionStopped(stopped)) }
        let pauseID = UUID()
        await withCheckedContinuation { continuation in
            paused = (pauseID, continuation)
            events.yield(.paused(reason))
            guard let link else { return }
            Task { [connection, weak self] in
                _ = try? await connection.terminalLink(after: link)
                await self?.resume(pauseID)
            }
        }
    }

    private func resume(_ pauseID: UUID) {
        if paused?.id == pauseID { reattach() }
    }

    // MARK: - From the host

    private func receive(_ message: TerminalMessage) {
        guard !hasEnded else { return }
        switch message {
        case .output(let message):
            let output = message.output
            seen = max(seen, output.end)
            guard passOver(output) == false else { return }
            skip(to: output.offset)
            let fresh = output.bytes.data.dropFirst(Int(clamping: received - output.offset))
            guard !fresh.isEmpty else { return }
            let replayed = Int(clamping: replayEnd > received ? replayEnd - received : 0)
            give(fresh.prefix(replayed), isReplay: true)
            give(fresh.dropFirst(replayed), isReplay: false)
        case .closed(let closed):
            end(.closed(closed.end.reason, exitStatus: closed.end.exitStatus))
        }
    }

    private func give(_ bytes: Data, isReplay: Bool) {
        guard !bytes.isEmpty else { return }
        events.yield(.output(TerminalOutput(offset: received, bytes: TerminalBytes(Data(bytes)), isReplay: isReplay)))
        received += UInt64(bytes.count)
        undrawn.append((received, bytes.count))
        undrawnBytes += bytes.count
    }

    /// Whether the view is too far behind to be given `output`, and from then on any more, until
    /// it catches up and an attach replays it.
    private func passOver(_ output: TerminalOutput) -> Bool {
        guard let attachment else { return false }
        if !attachment.passesOver {
            let fresh = output.end > received ? Int(clamping: output.end - max(received, output.offset)) : 0
            guard undrawnBytes + fresh > Self.undrawnLimit || (fresh > 0 && undrawn.count + 2 > Self.undrawnPieceLimit) else { return false }
        }
        attachment.passesOver = true
        return true
    }

    /// Output continues at `offset`; what is missing before it was lost.
    private func skip(to offset: UInt64) {
        guard offset > received else { return }
        events.yield(.lost(offset - received))
        received = offset
    }

    var keptInbox: TerminalInbox? { kept?.inbox }
    var heldUndrawn: Int { undrawnBytes }
    var heldPieces: Int { undrawn.count }
    var waitingInput: Int { input.count }

    /// As when the view has caught up after falling behind.
    func replaceAttachment() {
        if let attachment { replace(attachment) }
    }

    /// Whether no token, signer or typing is left in it.
    var holdsNothing: Bool { resumeToken == nil && signer == nil && input.isEmpty }

    private func end(_ ending: Ending) {
        guard !hasEnded else { return }
        hasEnded = true
        skip(to: seen)
        kept?.inbox.stop()
        kept = nil
        attachment?.inbox.stop()
        attachment = nil
        droppedLink = nil
        resumeToken = nil
        signer = nil
        input = TerminalInputQueue()
        undrawn = []
        connection.removeStopObserver(stopObserver)
        sessions.remove(self)
        events.yield(.ended(ending))
        events.finish()
        reattach()
    }

    // MARK: - To the host

    /// Sends what waits, one piece at a time: the host takes only the next in order. The same
    /// piece goes again, after a growing pause, while the host has no room for it.
    private func sendInput() {
        guard let attachment, !attachment.isSendingInput, !attachment.refusesInput else { return }
        attachment.isSendingInput = true
        attachment.sender = Task {
            defer { attachment.isSendingInput = false }
            var delay = Self.firstRetry
            while self.attachment === attachment, let piece = input.next() {
                do {
                    let reply = try await attachment.link.terminalRequest(
                        TerminalInputCommand(terminalID: id, seq: piece.seq, bytes: piece.bytes))
                    guard self.attachment === attachment else { return }
                    if reply.nextInput > piece.seq {
                        try input.applied(piece, next: reply.nextInput)
                        delay = Self.firstRetry
                    } else if reply.full {
                        try await Task.sleep(for: delay)
                        delay = min(delay * 2, Self.longestRetry)
                    } else {
                        throw ConnectionError.unexpectedMessage("the reply to terminal_input")
                    }
                } catch {
                    if (error as? ConnectionError)?.endsLink != true { stopInput(on: attachment, refusedWith: error) }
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
        events.yield(.paused(.refused(error.localizedDescription)))
    }

    /// Acknowledges what was drawn, the latest only while an earlier one is on its way. A refused
    /// one goes again, or the host could stop sending for good.
    private func sendAck() {
        guard let attachment, !attachment.isSendingAck else { return }
        attachment.isSendingAck = true
        Task {
            defer { attachment.isSendingAck = false }
            var delay = Self.firstRetry
            while self.attachment === attachment, attachment.acked < drawn {
                let offset = drawn
                do {
                    _ = try await attachment.link.terminalRequest(TerminalAckCommand(terminalID: id, offset: offset))
                    attachment.acked = offset
                    delay = Self.firstRetry
                } catch {
                    if (error as? ConnectionError)?.endsLink == true { return }
                    try? await Task.sleep(for: delay)
                    delay = min(delay * 2, Self.longestRetry)
                }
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

extension ConnectionError {
    /// The link is gone, for now or for good, rather than the host refusing.
    fileprivate var endsLink: Bool { isLost || isFinal }
}

/// Holds nothing typed, shown or secret in what a log or a dump prints.
extension TerminalSession: CustomStringConvertible, CustomReflectable {
    public nonisolated var description: String { "TerminalSession(\(id))" }
    public nonisolated var customMirror: Mirror { Mirror(self, children: []) }
}
