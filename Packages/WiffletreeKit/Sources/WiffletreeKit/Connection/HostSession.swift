import Foundation

/// One connection a host accepted: the challenge answered and `Hello` exchanged. It matches
/// responses to requests by id and hands events on in the order they came. It ends when the
/// channel does; `RemoteHostConnection` then opens another.
actor HostSession {
    let welcome: Welcome
    let level: AccessLevel
    nonisolated let hostID: KeyID
    nonisolated let deviceID: KeyID
    private let channel: any MessageChannel
    private let onEvent: @Sendable (HostEvent) -> Void
    private var pending: [String: CheckedContinuation<Data, any Error>] = [:]
    private var terminalInboxes: [UUID: TerminalInbox] = [:]
    /// Inboxes told where among the messages the reply to a request came.
    private var replyMarks: [String: TerminalInbox] = [:]
    private var endedWith: ConnectionError?
    private var reader: Task<ConnectionError, Never>?

    private init(
        channel: any MessageChannel,
        hostID: KeyID,
        deviceID: KeyID,
        welcome: Welcome,
        level: AccessLevel,
        onEvent: @escaping @Sendable (HostEvent) -> Void
    ) {
        self.channel = channel
        self.hostID = hostID
        self.deviceID = deviceID
        self.welcome = welcome
        self.level = level
        self.onEvent = onEvent
    }

    /// Answers the host's challenge on a channel opened on `/v1`, then exchanges `Hello`.
    static func open(
        _ channel: any MessageChannel,
        host: PairedHost,
        deviceKey: DeviceKey,
        appVersion: String,
        listsControl: Bool = false,
        onEvent: @escaping @Sendable (HostEvent) -> Void
    ) async throws(ConnectionError) -> HostSession {
        do throws(ConnectionError) {
            let level = try await answerChallenge(on: channel, host: host, deviceKey: deviceKey)
            try await channel.send(json: HelloLine(appVersion: appVersion, listsControl: listsControl), using: HostJSON.encoder)
            let answer = try await channel.receive(json: HelloAnswer.self, within: handshakeStepLimit, using: HostJSON.decoder)
            guard let welcome = answer.welcome else {
                throw .incompatible(hostVersion: answer.refused?.hostVersion ?? "unknown")
            }
            let session = HostSession(
                channel: channel, hostID: host.id, deviceID: deviceKey.id, welcome: welcome, level: level, onEvent: onEvent)
            await session.startReading()
            return session
        } catch {
            channel.close()
            throw error
        }
    }

    /// Signs the host's challenge with the device key, after checking the host is the paired one.
    private static func answerChallenge(on channel: any MessageChannel, host: PairedHost, deviceKey: DeviceKey) async throws(ConnectionError) -> AccessLevel {
        let challenge = try await channel.receive(json: Challenge.self, within: handshakeStepLimit)
        guard KeyID(hex: challenge.hostID) == host.id else { throw .keyChanged }
        guard let bytes = Data(base64Encoded: challenge.challenge),
              let signature = try? deviceKey.sign(Pairing.challengeMessage(challenge: bytes, hostID: host.id, deviceID: deviceKey.id))
        else { throw .unexpectedMessage("a malformed challenge") }
        try await channel.send(json: ChallengeAnswer(deviceID: deviceKey.id.hex, signature: signature.base64EncodedString()))
        switch try await channel.receive(json: ChallengeVerdict.self, within: handshakeStepLimit) {
        case .accepted(let level): return level
        case .unpaired: throw .unpaired
        }
    }

    /// Whether the host offers this device Face ID for Control. Without it nothing about Face ID is
    /// asked, prompted or said.
    nonisolated var offersControlCheck: Bool { level == .control && welcome.capabilities.contains("control-check") }

    /// Sends `command` and waits for the response with its id. Refuses a command of a terminal or of
    /// Face ID, whatever type it is written as: only `terminalRequest` and `controlRequest` send those.
    func request<Command: HostCommand>(_ command: Command) async throws(ConnectionError) -> Command.Reply {
        let line = requestLine(command)
        guard !line.type.hasPrefix("terminal_") else { throw .terminalNotOffered }
        guard !line.type.hasPrefix("control_") else { throw .controlNotOffered }
        return try await send(line)
    }

    /// Sends a command of Face ID for Control, only to a host that offers it. With a `limit`, closes
    /// the connection if the host takes longer to answer.
    func controlRequest<Command: ControlCommand>(_ command: Command, within limit: Duration? = nil) async throws(ConnectionError) -> Command.Reply {
        guard offersControlCheck else { throw .controlNotOffered }
        let line = requestLine(command)
        guard let limit else { return try await send(line) }
        return try await answered(within: limit) { () async throws(ConnectionError) in try await self.send(line) }
    }

    /// Sends a terminal's command, only to a host that offers terminals. `inbox` is told where
    /// the reply came among its messages, refused or not.
    func terminalRequest<Command: TerminalCommand>(_ command: Command, marking inbox: TerminalInbox? = nil) async throws(ConnectionError) -> Command.Reply {
        let line = requestLine(command)
        replyMarks[line.id] = inbox
        // Unless the reply's frame already did.
        defer { markReply(to: line.id) }
        guard welcome.capabilities.contains("terminal") else { throw .terminalNotOffered }
        return try await send(line)
    }

    private func markReply(to id: String) {
        replyMarks.removeValue(forKey: id)?.markReply()
    }

    private func requestLine<Command: HostCommand>(_ command: Command) -> RequestLine<Command> {
        RequestLine(version: welcome.protocol, id: UUID().uuidString, command: command)
    }

    private func send<Command: HostCommand>(_ request: RequestLine<Command>) async throws(ConnectionError) -> Command.Reply {
        if let endedWith { throw endedWith }
        let id = request.id
        guard let line = try? HostJSON.encoder.encode(request) else {
            throw .unexpectedMessage("could not encode \(Command.type)")
        }
        let response: Data
        do {
            response = try await withCheckedThrowingContinuation { continuation in
                pending[id] = continuation
                Task { [channel] in
                    do throws(ConnectionError) {
                        try await channel.send(String(decoding: line, as: UTF8.self))
                    } catch {
                        self.resolve(id, with: .failure(error))
                    }
                }
            }
        } catch {
            throw error as? ConnectionError ?? .closed
        }
        guard let box = try? HostJSON.decoder.decode(ResultBox<Command.Reply>.self, from: response) else {
            throw .unexpectedMessage("the reply to \(Command.type)")
        }
        if let result = box.result { return result }
        if let nothing = NoReply() as? Command.Reply { return nothing }
        throw .unexpectedMessage("no result for \(Command.type)")
    }

    /// `request`, closing the connection if the host takes longer than `limit` to answer.
    func request<Command: HostCommand>(_ command: Command, within limit: Duration) async throws(ConnectionError) -> Command.Reply {
        try await answered(within: limit) { () async throws(ConnectionError) in try await self.request(command) }
    }

    private func answered<Reply>(within limit: Duration, _ send: () async throws(ConnectionError) -> Reply) async throws(ConnectionError) -> Reply {
        let timedOut = Latch()
        let timer = Task { [channel] in
            try await Task.sleep(for: limit)
            timedOut.set()
            channel.close()
        }
        defer { timer.cancel() }
        do {
            return try await send()
        } catch {
            throw timedOut.isSet ? .timedOut : error
        }
    }

    /// Waits until the connection ends, and says why.
    func ended() async -> ConnectionError {
        await reader?.value ?? endedWith ?? .closed
    }

    /// Delivers terminal messages from now on, and stops the inbox when the connection drops.
    func deliverTerminalMessages(to inbox: TerminalInbox) {
        guard endedWith == nil else { return inbox.stop() }
        let id = UUID()
        terminalInboxes[id] = inbox
        inbox.sink.onTermination = { [weak self] _ in
            Task { await self?.removeTerminalInbox(id) }
        }
    }

    private func removeTerminalInbox(_ id: UUID) {
        terminalInboxes[id] = nil
    }

    func close() {
        channel.close()
    }

    private func startReading() {
        reader = Task { await read() }
    }

    private func read() async -> ConnectionError {
        while true {
            do {
                deliver(try await channel.receive())
            } catch {
                endedWith = error
                for continuation in pending.values { continuation.resume(throwing: error) }
                pending = [:]
                for inbox in terminalInboxes.values { inbox.stop() }
                terminalInboxes = [:]
                return error
            }
        }
    }

    /// Routes one frame: an event to `onEvent`, a terminal's message to the terminals, a response
    /// to its request. Frames this client cannot read are skipped.
    private func deliver(_ text: String) {
        guard let frame = try? HostJSON.decoder.decode(InboundFrame.self, from: Data(text.utf8)) else { return }
        if let event = frame.event {
            onEvent(event)
        } else if let message = frame.terminalMessage {
            for inbox in terminalInboxes.values { inbox.deliver(message) }
        } else if let id = frame.id {
            resolve(id, with: frame.error.map { .failure(refusal($0, frame.code?.known)) } ?? .success(Data(text.utf8)))
        }
    }

    /// A code means something only from a host that offers this device the check.
    private func refusal(_ words: String, _ code: RefusalCode?) -> ConnectionError {
        guard offersControlCheck, let code else { return .commandFailed(words) }
        return .refused(words, code)
    }

    private func resolve(_ id: String, with result: Result<Data, ConnectionError>) {
        markReply(to: id)
        pending.removeValue(forKey: id)?.resume(with: result.mapError { $0 })
    }
}
