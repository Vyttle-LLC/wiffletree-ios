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
    private var terminalSinks: [UUID: AsyncStream<TerminalInbox.Item>.Continuation] = [:]
    /// Inboxes told where among the messages the reply to a request came.
    private var replyMarks: [String: AsyncStream<TerminalInbox.Item>.Continuation] = [:]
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
        onEvent: @escaping @Sendable (HostEvent) -> Void
    ) async throws(ConnectionError) -> HostSession {
        do throws(ConnectionError) {
            let level = try await answerChallenge(on: channel, host: host, deviceKey: deviceKey)
            try await channel.send(json: HelloLine(appVersion: appVersion), using: HostJSON.encoder)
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

    /// Sends `command` and waits for the response with its id. Refuses a terminal's command,
    /// whatever type it is written as: only `terminalRequest` sends those.
    func request<Command: HostCommand>(_ command: Command) async throws(ConnectionError) -> Command.Reply {
        let line = requestLine(command)
        guard !line.type.hasPrefix("terminal_") else { throw .terminalNotOffered }
        return try await send(line)
    }

    /// Sends a terminal's command, only to a host that offers terminals. `inbox` is told where
    /// the reply came among its messages, refused or not.
    func terminalRequest<Command: TerminalCommand>(_ command: Command, marking inbox: TerminalInbox? = nil) async throws(ConnectionError) -> Command.Reply {
        let line = requestLine(command)
        replyMarks[line.id] = inbox?.sink
        // Unless the reply's frame already did.
        defer { markReply(to: line.id) }
        guard welcome.capabilities.contains("terminal") else { throw .terminalNotOffered }
        return try await send(line)
    }

    private func markReply(to id: String) {
        replyMarks.removeValue(forKey: id)?.yield(.reply)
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
        let timedOut = Latch()
        let timer = Task { [channel] in
            try await Task.sleep(for: limit)
            timedOut.set()
            channel.close()
        }
        defer { timer.cancel() }
        do {
            return try await request(command)
        } catch {
            throw timedOut.isSet ? .timedOut : error
        }
    }

    /// Waits until the connection ends, and says why.
    func ended() async -> ConnectionError {
        await reader?.value ?? endedWith ?? .closed
    }

    /// Yields every terminal message from now on, and finishes when the connection drops.
    func deliverTerminalMessages(to sink: AsyncStream<TerminalInbox.Item>.Continuation) {
        guard endedWith == nil else { return sink.finish() }
        let id = UUID()
        terminalSinks[id] = sink
        sink.onTermination = { [weak self] _ in
            Task { await self?.removeTerminalSink(id) }
        }
    }

    private func removeTerminalSink(_ id: UUID) {
        terminalSinks[id] = nil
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
                for sink in terminalSinks.values { sink.finish() }
                terminalSinks = [:]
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
            for sink in terminalSinks.values { sink.yield(.message(message)) }
        } else if let id = frame.id {
            resolve(id, with: frame.error.map { .failure(ConnectionError.commandFailed($0)) } ?? .success(Data(text.utf8)))
        }
    }

    private func resolve(_ id: String, with result: Result<Data, ConnectionError>) {
        markReply(to: id)
        pending.removeValue(forKey: id)?.resume(with: result.mapError { $0 })
    }
}
