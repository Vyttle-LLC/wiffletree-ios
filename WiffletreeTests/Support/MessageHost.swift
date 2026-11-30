import Foundation
import Synchronization
import WiffletreeKit

/// A host that outlives the app's launches: it stores each message once by its id, holds uploads
/// and resolves Inbox items as the real one does, and counts every command that reached it. Two
/// projects, `p` and `q`, each with a coordinator and an open Inbox question.
final class MessageHost: Sendable {
    /// What goes wrong with a command.
    enum Fault: Sendable {
        /// It never reaches the host.
        case lost
        /// The host carries it out and the reply is lost.
        case replyLost
        /// It is not sent, as the connection is down.
        case notSent
        /// It is refused.
        case refused(String)
        /// It does not reach the host until `resume`, as when iOS ends the app meanwhile.
        case held
        /// The host carries it out; the reply waits for `resume`.
        case replyHeld
        /// It never reaches the host, which the app learns only at `resume`.
        case heldThenLost
        /// The host carries it out; the reply is lost, which the app learns only at `resume`.
        case replyHeldThenLost
    }

    private struct State {
        var messages: [String] = []
        var stored: [String: Message] = [:]
        var used: [String: [String]] = [:]
        var uploads: [String: Data] = [:]
        var answered: [String: String] = [:]
        var sends: [SendCommand] = []
        var pieces: [UploadAttachmentCommand] = []
        var requests = 0
        var archived: Set<String> = []
        var fault: (@Sendable (any HostCommand) -> Fault?)?
    }

    private let state = Mutex(State())
    private let gate = AsyncStream<Void>.makeStream()

    /// Every `send` that reached the host, repeats included.
    var sends: [SendCommand] { state.withLock { $0.sends } }
    var pieces: [UploadAttachmentCommand] { state.withLock { $0.pieces } }
    /// The bodies stored, each once.
    var posted: [String] { state.withLock { state in state.messages.map { state.stored[$0]!.body } } }
    var answered: [String: String] { state.withLock { $0.answered } }
    /// Commands that change something, as they were asked for, whether or not they arrived.
    var requests: Int { state.withLock { $0.requests } }

    func fail(_ fault: (@Sendable (any HostCommand) -> Fault?)?) {
        state.withLock { $0.fault = fault }
    }

    func failSend(_ fault: Fault) {
        fail { $0 is SendCommand ? fault : nil }
    }

    /// Lets held commands go on.
    func resume() {
        gate.continuation.finish()
    }

    /// As the host does an hour later or when it restarts.
    func dropUploads() {
        state.withLock { $0.uploads = [:] }
    }

    func replaceCoordinator(of project: String) {
        state.withLock { _ = $0.archived.insert(project) }
    }

    func resolveOnMac(_ item: String) {
        state.withLock { $0.answered[item] = "From the Mac" }
    }

    func connect() -> any HostConnection { Link(host: self) }

    fileprivate func request(_ command: any HostCommand) async throws -> any Sendable {
        if command is SnapshotCommand { return snapshot }
        if let messages = command as? MessagesCommand {
            return state.withLock { state in
                state.messages.compactMap { state.stored[$0] }.filter { $0.recipient == messages.sessionID }
            }
        }
        let changes = command is SendCommand || command is UploadAttachmentCommand
            || command is ResolveAttentionCommand || command is DismissAttentionCommand
        let fault = state.withLock { state in
            if changes { state.requests += 1 }
            return state.fault?(command)
        }
        switch fault {
        case .lost: throw ConnectionError.closed
        case .notSent: throw ConnectionError.notConnected
        case .refused(let reason): throw ConnectionError.commandFailed(reason)
        case .held:
            for await _ in gate.stream {}
            return try carryOut(command)
        case .replyLost:
            _ = try carryOut(command)
            throw ConnectionError.closed
        case .replyHeld:
            let reply = try carryOut(command)
            for await _ in gate.stream {}
            return reply
        case .heldThenLost:
            for await _ in gate.stream {}
            throw ConnectionError.closed
        case .replyHeldThenLost:
            _ = try carryOut(command)
            for await _ in gate.stream {}
            throw ConnectionError.closed
        case nil: return try carryOut(command)
        }
    }

    private func carryOut(_ command: any HostCommand) throws -> any Sendable {
        try state.withLock { state throws -> any Sendable in
            switch command {
            case let send as SendCommand:
                state.sends.append(send)
                // The host checks the recipient before it looks the id up.
                guard !state.archived.contains(String(send.recipient.dropFirst())) || send.recipient.hasPrefix("new-") else {
                    throw ConnectionError.commandFailed("C is archived; restore it before sending")
                }
                if let stored = state.stored[send.id] {
                    guard stored.body == send.body, stored.recipient == send.recipient, state.used[send.id] == send.uploads else {
                        throw ConnectionError.commandFailed("Message ID reused with a different payload")
                    }
                    return stored
                }
                guard send.uploads.allSatisfy({ state.uploads[$0] != nil }) else {
                    throw ConnectionError.commandFailed("No upload has that id")
                }
                for id in send.uploads { state.uploads[id] = nil }
                let body = String(decoding: try JSONEncoder().encode(send.body), as: UTF8.self)
                let json = #"""
                {"id": "\#(send.id)", "sequence": \#(state.messages.count + 1), "projectId": "p", "recipient": "\#(send.recipient)",
                 "body": \#(body), "receipt": "queued", "createdAt": 0,
                 "attachments": [\#(send.uploads.map { #"{"path": "/\#($0).jpg", "size": 1, "image": "jpeg"}"# }.joined(separator: ","))]}
                """#
                let message = try JSONDecoder().decode(Message.self, from: Data(json.utf8))
                state.messages.append(send.id)
                state.stored[send.id] = message
                state.used[send.id] = send.uploads
                return message
            case let piece as UploadAttachmentCommand:
                guard !state.used.values.joined().contains(piece.uploadID) else {
                    throw ConnectionError.commandFailed("That upload was already sent")
                }
                guard piece.offset == 0 || state.uploads[piece.uploadID] != nil else {
                    throw ConnectionError.commandFailed("No upload has that id; start it at offset 0")
                }
                state.pieces.append(piece)
                var data = state.uploads[piece.uploadID] ?? Data()
                if data.count == piece.offset { data += Data(base64Encoded: piece.bytes)! }
                state.uploads[piece.uploadID] = data
                return Uploaded(uploadID: piece.uploadID, stored: data.count)
            case let answer as ResolveAttentionCommand:
                guard state.answered[answer.id] == nil else {
                    throw ConnectionError.commandFailed("Request already resolved; stale answer rejected")
                }
                state.answered[answer.id] = answer.answer
                return try Self.attention(answer.id)
            case let dismissal as DismissAttentionCommand:
                state.answered[dismissal.id] = "Dismissed by the human"
                return try Self.attention(dismissal.id)
            default:
                throw ConnectionError.commandFailed("Not faked")
            }
        }
    }

    private static func attention(_ id: String) throws -> Attention {
        try JSONDecoder().decode(Attention.self, from: Data(item(id).utf8))
    }

    private static func item(_ id: String) -> String {
        let operation = id.hasPrefix("publish") ? "publish:1" : "question:\(id)"
        return #"{"id": "\#(id)", "projectId": "p", "sessionId": "sp", "operationId": "\#(operation)", "prompt": "Which?", "options": ["Red", "Blue"]}"#
    }

    private var snapshot: Snapshot {
        let (answered, archived) = state.withLock { ($0.answered, $0.archived) }
        let projects = ["p", "q"].map { #"{"id": "\#($0)", "name": "Project \#($0)"}"# }
        let sessions = ["p", "q"].map { project in
            let id = archived.contains(project) ? "new-\(project)" : "s\(project)"
            return #"{"id": "\#(id)", "projectId": "\#(project)", "name": "C", "role": "project_orchestrator", "provider": "claude", "status": "ready"}"#
        }
        let items = ["a", "b", "publish"].filter { answered[$0] == nil }.map(Self.item)
        let json = #"{"projects": [\#(projects.joined(separator: ","))], "sessions": [\#(sessions.joined(separator: ","))], "attention": [\#(items.joined(separator: ","))]}"#
        return try! JSONDecoder().decode(Snapshot.self, from: Data(json.utf8))
    }
}

/// One launch's connection to the host.
private final class Link: HostConnection {
    let events: AsyncStream<HostEvent>
    let states: AsyncStream<ConnectionState>
    private let host: MessageHost

    init(host: MessageHost) {
        self.host = host
        events = AsyncStream { _ in }
        states = AsyncStream { continuation in
            continuation.yield(.connected(address: HostAddress(host: "studio.local"), level: .control, capabilities: ["uploads"]))
        }
    }

    func request<Command: HostCommand>(_ command: Command) async throws -> Command.Reply {
        try await host.request(command) as! Command.Reply
    }

    func close() {}
}
