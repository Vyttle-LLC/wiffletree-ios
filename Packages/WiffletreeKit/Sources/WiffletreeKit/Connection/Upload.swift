import Foundation

/// A file going up to the host in pieces with `upload_attachment`, so a message's `uploads` can
/// name it (`docs/remote-protocol.md`, "Uploads"). It remembers how much the host holds, so a
/// cut-off upload resumes there.
public struct Upload: Equatable, Sendable {
    /// The largest piece the host accepts.
    public static let pieceLimit = 128 * 1024
    /// The host's limit for one attachment.
    public static let sizeLimit = 50 * 1024 * 1024

    public let id: String
    public let name: String
    public let data: Data
    /// How many bytes the host holds: where the next piece starts.
    public private(set) var stored = 0
    private var answered = false

    /// - Parameter stored: How many bytes the host said it holds, for an upload begun before.
    public init(id: String = UUID().uuidString, name: String, data: Data, stored: Int = 0) {
        self.id = id
        self.name = name
        self.data = data
        self.stored = min(max(stored, 0), data.count)
        answered = self.stored > 0
    }

    /// Whether the host holds the whole file, so a message may name it.
    public var isComplete: Bool { answered && stored == data.count }

    public var fraction: Double { data.isEmpty ? (isComplete ? 1 : 0) : Double(stored) / Double(data.count) }

    /// The piece that continues where the host's copy ends, or nil once it holds the whole file.
    /// An empty file is one empty piece.
    public var nextPiece: UploadAttachmentCommand? {
        guard !isComplete else { return nil }
        let end = min(stored + Self.pieceLimit, data.count)
        let piece = data[data.startIndex + stored ..< data.startIndex + end]
        return UploadAttachmentCommand(uploadID: id, name: name, offset: stored, bytes: piece.base64EncodedString())
    }

    /// Takes in the host's answer to a piece.
    public mutating func record(_ uploaded: Uploaded) {
        stored = min(max(uploaded.stored, 0), data.count)
        answered = true
    }
}

/// Sends uploads piece by piece. A piece lost to a dropped connection goes again once the host
/// is back, for up to `patience`; a refusal ends the upload with the host's reason.
public struct Uploader: Sendable {
    private let store: @Sendable (UploadAttachmentCommand) async throws -> Uploaded
    private let pause: Duration
    private let patience: Duration
    private let sleep: @Sendable (Duration) async throws -> Void

    /// - Parameter tap: The tap that began the send, which may prompt for Face ID once, between any
    ///   two pieces.
    public init(
        connection: any HostConnection,
        tap: ControlTap? = nil,
        pause: Duration = .seconds(1),
        patience: Duration = .seconds(60),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        let store: @Sendable (UploadAttachmentCommand) async throws -> Uploaded = { piece in
            guard let tap else { return try await connection.request(piece) }
            return try await connection.request(piece, from: tap)
        }
        self.init(store: store, pause: pause, patience: patience, sleep: sleep)
    }

    init(
        store: @escaping @Sendable (UploadAttachmentCommand) async throws -> Uploaded,
        pause: Duration,
        patience: Duration,
        sleep: @escaping @Sendable (Duration) async throws -> Void
    ) {
        self.store = store
        self.pause = pause
        self.patience = patience
        self.sleep = sleep
    }

    /// Sends `upload`'s remaining pieces, telling `progress` after each answer, and returns the
    /// finished upload. Throws the reason it stopped; `progress` last saw where to resume.
    public func send(_ upload: Upload, progress: @Sendable (Upload) async -> Void = { _ in }) async throws -> Upload {
        guard upload.data.count <= Upload.sizeLimit else {
            throw ConnectionError.commandFailed("\(upload.name) is over 50 MB")
        }
        var upload = upload
        var waited = Duration.zero
        while let piece = upload.nextPiece {
            do {
                upload.record(try await store(piece))
                waited = .zero
                await progress(upload)
            } catch let error as ConnectionError where error.isLost && waited < patience {
                try await sleep(pause)
                waited += pause
            }
        }
        return upload
    }
}

extension ConnectionError {
    /// The connection dropped or the host did not answer, rather than refusing: worth sending
    /// again once it is back.
    var isLost: Bool {
        switch self {
        case .closed, .timedOut, .unreachable, .notConnected: true
        default: false
        }
    }

    /// The host refused a piece or a message because it no longer holds an upload: it dropped it
    /// after an hour or a restart. A stored message is answered even without its uploads, so for
    /// a message this means the host does not hold it.
    public var isUploadGone: Bool {
        if case .commandFailed(let reason) = self { reason.hasPrefix("No upload has that id") } else { false }
    }

    /// The command may have reached the host although no reply came.
    public var mayHaveArrived: Bool {
        switch self {
        case .notConnected, .commandFailed, .refused, .controlNotOffered: false
        default: true
        }
    }

    /// The host answered: with a refusal, or with something this app can't read. Asking again
    /// would bring the same.
    public var wasAnswered: Bool {
        switch self {
        case .commandFailed, .unexpectedMessage, .refused: true
        default: false
        }
    }

    /// The host refused an answer because the Inbox item already has one.
    public var isAlreadyResolved: Bool {
        if case .commandFailed(let reason) = self { reason.hasPrefix("Request already resolved") } else { false }
    }
}
