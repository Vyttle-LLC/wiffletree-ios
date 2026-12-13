import Foundation
import Observation
import WiffletreeKit

/// One host as the screens see it: its live connection, the connection's state and the latest
/// snapshot, kept current from the host's events on the main actor.
@MainActor
@Observable
final class LiveHost: Identifiable {
    let id: HostID
    /// The paired host as last stored; nil for the demo.
    private(set) var paired: PairedHost?
    private(set) var connection: any HostConnection
    private(set) var state = ConnectionState.connecting
    /// The workspace as the host last described it; nil until the first snapshot arrives.
    private(set) var snapshot: Snapshot?
    /// When the shown snapshot was asked for.
    private(set) var snapshotAt: Date?
    /// When this iPhone last had a connection to the host.
    private(set) var lastSeen: Date?
    /// Where what is written for the host is kept; nil for the demo, which keeps it in memory, and
    /// once the host is stopped, so nothing is written for a host that was removed.
    @ObservationIgnored private(set) var drafts: DraftStore?
    /// `stop()` ended the connection for good: nothing more is sent to the host.
    @ObservationIgnored private(set) var isStopped = false
    /// Counts the connections made, so that a snapshot asked for on an earlier one is told apart.
    private var connections = 0
    /// Which connection the shown snapshot was asked for on.
    private var snapshotConnection: Int?
    /// Why the last try failed, until a try connects.
    private(set) var lastFailure: ConnectionError?
    /// Face ID for Control on this host; nil for the demo.
    let control: HostControl?

    @ObservationIgnored private let connect: () throws -> any HostConnection
    @ObservationIgnored private let reload: () -> PairedHost?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    /// Counts the times a read grew too old for its pull request to be ready, so that what shows
    /// `ready` asks again: time passing is no change to see.
    private var expiries = 0
    @ObservationIgnored private var expiring: Task<Void, Never>?
    @ObservationIgnored private let onSeen: (Date) -> Void
    @ObservationIgnored private let onStopped: (ConnectionError) -> Void
    @ObservationIgnored private var watchers: [Task<Void, Never>] = []
    @ObservationIgnored private var refresher: Task<Void, Never>?
    @ObservationIgnored private var wantsSnapshot = false
    /// Waits to fetch again after a failed fetch.
    @ObservationIgnored private var retrying: Task<Void, Never>?
    @ObservationIgnored private var failedFetches = 0
    @ObservationIgnored private var subscribers: [UUID: AsyncStream<HostEvent>.Continuation] = [:]
    @ObservationIgnored private var chats: [String: ProjectChat] = [:]

    /// - Parameters:
    ///   - connect: Opens a connection, again for each `restart()`.
    ///   - reload: The stored host, which a connection updates with where the host answered.
    ///   - onSeen: Told each time the connection opens or drops, to remember when it was last up.
    ///   - onStopped: Told when the connection stops for good, such as when the host no longer
    ///     knows this iPhone.
    init(
        id: HostID,
        paired: PairedHost?,
        lastSeen: Date?,
        drafts: DraftStore? = nil,
        connect: @escaping () throws -> any HostConnection,
        reload: @escaping () -> PairedHost? = { nil },
        control: HostControl? = nil,
        now: @escaping () -> Date = Date.init,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        onSeen: @escaping (Date) -> Void = { _ in },
        onStopped: @escaping (ConnectionError) -> Void = { _ in }
    ) {
        self.id = id
        self.paired = paired
        self.lastSeen = lastSeen
        self.drafts = drafts
        self.connect = connect
        self.reload = reload
        self.control = control
        self.now = now
        self.sleep = sleep
        self.onSeen = onSeen
        self.onStopped = onStopped
        connection = Self.open(connect)
        watch()
    }

    var name: String { paired?.name ?? DemoHostConnection.name }
    var isDemo: Bool { id == .demo }

    var status: HostStatus {
        HostStatus(state: state, isDemo: isDemo, lastSeen: lastSeen, lastFailure: lastFailure, now: now())
    }

    var isConnected: Bool {
        if case .connected = state { true } else { false }
    }

    /// Whether the shown snapshot was asked for on the connection that is up now.
    var hasAnswered: Bool { isConnected && snapshotConnection == connections }

    /// What the host lets this iPhone do: as the live connection says, else as last stored.
    var level: AccessLevel {
        if case .connected(_, let level, _) = state { level } else { paired?.level ?? .control }
    }

    /// The optional commands the live connection offers, such as `uploads`; none while it is down.
    var capabilities: Set<String> {
        if case .connected(_, _, let capabilities) = state { capabilities } else { [] }
    }

    /// Whether the live connection offers Face ID for Control to this iPhone.
    var offersControlCheck: Bool {
        !isDemo && level == .control && capabilities.contains("control-check")
    }

    /// The notes about Face ID for Control: only while the live connection offers the check, since
    /// a snapshot from before may outlast it. None of a kind this app does not know.
    var controlNotes: [ControlNote] {
        guard offersControlCheck else { return [] }
        return snapshot?.controlNotes.filter { $0.kind != .unknown } ?? []
    }

    /// Open Inbox items, which need an answer.
    var openAttentionCount: Int {
        snapshot?.attention.count { $0.answer == nil } ?? 0
    }

    /// The pull requests that are ready to merge now. Every list, count and mark of them is of these.
    /// None is until this connection has answered: a hold may have been set while it was down.
    var ready: ReadyPullRequests {
        _ = expiries
        guard let snapshot else { return .none }
        return ReadyPullRequests(in: snapshot, isConnected: hasAnswered, at: now())
    }

    /// What Home's card counts: open Inbox items and ready pull requests, once each.
    var needYouCount: Int { openAttentionCount + ready.count }

    /// All the Inbox shows: that, and the notes about terminals, once each.
    var inboxCount: Int {
        needYouCount + (snapshot?.terminalNotes.count ?? 0) + controlNotes.count
    }

    /// The connection a web page's files come from now. Pages need `folders` to check symlinks,
    /// and a connected host that does not list it is too old.
    var connectionForPages: any HostConnection {
        get throws {
            guard !isConnected || capabilities.contains("folders") else {
                throw ConnectionError.commandFailed("Update Wiffletree on \(name) to open web pages.")
            }
            return connection
        }
    }

    /// The host's events from now on, for screens that fetch more than the snapshot, such as a
    /// conversation's steps. The stream ends when the connection does.
    func events() -> AsyncStream<HostEvent> {
        let (stream, continuation) = AsyncStream<HostEvent>.makeStream()
        let id = UUID()
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.subscribers[id] = nil }
        }
        return stream
    }

    /// A project's conversation, kept while this host is, so a chat opened again, even while the
    /// host is unreachable, shows the history it loaded.
    func chat(of projectID: String) -> ProjectChat {
        if let chat = chats[projectID] { return chat }
        let chat = ProjectChat(host: self, projectID: projectID)
        chats[projectID] = chat
        return chat
    }

    /// Drops the connection and opens a new one: "Try again", or the demo started over. The
    /// conversations stay, and refresh once the new connection answers.
    func restart() {
        disconnect()
        state = .connecting
        lastFailure = nil
        snapshot = nil
        snapshotAt = nil
        connection = Self.open(connect)
        watch()
    }

    /// Fetches the snapshot again, as no event says that a check of GitHub worked. While the
    /// connection is down there is nothing to fetch, and one comes when it is back.
    func refresh() {
        if isConnected { refreshSnapshot() }
    }

    /// Ends the connection for good.
    func stop() {
        disconnect()
        // Each conversation holds its host, so the host lets them go.
        chats = [:]
        isStopped = true
        if let paired { drafts?.stopObserving(paired.id) }
        drafts = nil
    }

    private func disconnect() {
        watchers.forEach { $0.cancel() }
        watchers = []
        refresher?.cancel()
        refresher = nil
        expiring?.cancel()
        expiring = nil
        retrying?.cancel()
        retrying = nil
        subscribers.values.forEach { $0.finish() }
        subscribers = [:]
        connection.close()
    }

    // MARK: - Applying the connection's states and events

    private func watch() {
        let connection = connection
        watchers = [
            Task { [weak self] in
                for await state in connection.states { self?.apply(state) }
            },
            Task { [weak self] in
                for await event in connection.events { self?.apply(event) }
            },
        ]
    }

    private func apply(_ state: ConnectionState) {
        let wasConnected = isConnected
        self.state = state
        switch state {
        case .connected:
            connections += 1
            failedFetches = 0
            lastFailure = nil
            if let stored = reload() { paired = stored }
            seen()
            refreshSnapshot()
            if offersControlCheck, let control { Task { await control.refresh() } }
        case .failed(let error):
            control?.disconnected()
            lastFailure = error
            if wasConnected { seen() }
            onStopped(error)
        case .waiting(_, let error):
            control?.disconnected()
            lastFailure = error
            if wasConnected { seen() }
        case .closed:
            if wasConnected { seen() }
        case .connecting:
            break
        }
    }

    private func apply(_ event: HostEvent) {
        switch event.kind {
        case .state, .resync, .attention: refreshSnapshot()
        case .steps, .progress, .usage, .terminal, .unknown: break
        }
        subscribers.values.forEach { $0.yield(event) }
    }

    private func seen() {
        guard !isDemo else { return }
        let date = now()
        lastSeen = date
        onSeen(date)
    }

    /// Fetches the snapshot, once more after the current fetch when another change arrives
    /// meanwhile, so the newest always lands last. One that gets no answer while connected is tried
    /// again; one whose answer can't be used waits for the next change or a screen's minute.
    private func refreshSnapshot() {
        wantsSnapshot = true
        retrying?.cancel()
        retrying = nil
        guard refresher == nil else { return }
        let connection = connection
        refresher = Task { [weak self] in
            while let self, self.wantsSnapshot, !Task.isCancelled {
                self.wantsSnapshot = false
                let asked = self.now()
                let askedOn = self.connections
                let snapshot: Snapshot
                do {
                    snapshot = try await connection.request(SnapshotCommand())
                } catch {
                    guard !Task.isCancelled else { break }
                    let wasAnswered = (error as? ConnectionError)?.wasAnswered == true
                    if !self.wantsSnapshot && !wasAnswered { self.retryLater() }
                    continue
                }
                guard !Task.isCancelled else { break }
                self.failedFetches = 0
                self.snapshotAt = asked
                self.snapshotConnection = askedOn
                self.snapshot = snapshot.withoutClosedProjects()
                self.watchExpiry()
            }
            // A cancelled fetch's slot may already hold the next connection's.
            if !Task.isCancelled { self?.refresher = nil }
        }
    }

    /// Without a connection there is nothing to ask, and the next one asks.
    private func retryLater() {
        guard isConnected else { return }
        failedFetches += 1
        retrying = Task { [weak self, sleep, delay = Backoff().delay(after: failedFetches)] in
            guard (try? await sleep(delay)) != nil, !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    /// Waits until the first ready pull request's read is too old, then for the next.
    private func watchExpiry() {
        expiring?.cancel()
        guard let expires = ready.expires else { return }
        // A moment later, so that it has passed for certain.
        let wait = max(0, expires.timeIntervalSince(now())) + 0.1
        expiring = Task { [weak self, sleep] in
            guard (try? await sleep(.seconds(wait))) != nil, !Task.isCancelled, let self else { return }
            self.expiries += 1
            self.watchExpiry()
        }
    }

    private static func open(_ connect: () throws -> any HostConnection) -> any HostConnection {
        do {
            return try connect()
        } catch {
            return UnopenedConnection(error: .commandFailed("Couldn't open a connection: \(error.localizedDescription)"))
        }
    }
}

/// A connection that could not open, such as when the device key is unreadable: it fails at
/// once with the reason.
private final class UnopenedConnection: HostConnection {
    let events: AsyncStream<HostEvent>
    let states: AsyncStream<ConnectionState>
    private let error: ConnectionError

    init(error: ConnectionError) {
        self.error = error
        events = AsyncStream { $0.finish() }
        states = AsyncStream { continuation in
            continuation.yield(.failed(error))
            continuation.finish()
        }
    }

    func request<Command: HostCommand>(_ command: Command) async throws -> Command.Reply {
        throw error
    }

    func close() {}
}
