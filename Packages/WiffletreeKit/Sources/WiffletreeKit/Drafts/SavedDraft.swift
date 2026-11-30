import Foundation

/// Whose draft it is: one project on one paired host.
public struct DraftKey: Hashable, Codable, Sendable {
    public let host: KeyID
    public let projectID: String

    public init(host: KeyID, projectID: String) {
        self.host = host
        self.projectID = projectID
    }
}

/// What a conversation's composer holds, as kept on disk between launches.
public struct SavedDraft: Codable, Equatable, Sendable {
    /// A photo in the composer; its bytes are a file of their own.
    public struct Photo: Codable, Equatable, Sendable {
        /// Names the photo's file. The upload's id changes when the upload starts over.
        public let id: UUID
        public let name: String
        public let size: Int
        public let addedAt: Date
        public let uploadID: String
        /// How many bytes the host has said it holds.
        public let stored: Int

        public init(id: UUID, name: String, size: Int, addedAt: Date, uploadID: String, stored: Int) {
            self.id = id
            self.name = name
            self.size = size
            self.addedAt = addedAt
            self.uploadID = uploadID
            self.stored = stored
        }
    }

    public var text: String
    public var photos: [Photo]
    /// How many photos have been named for this message, so names stay unique within it.
    public var photosNamed: Int
    public var unsent: UnsentMessage?
    /// Names of the photos removed to make room, until the person has been told.
    public var removedPhotos: [String]

    /// Names of the photos whose files were gone, until the person has been told.
    public var lostPhotos: [String]

    public init(
        text: String = "", photos: [Photo] = [], photosNamed: Int = 0, unsent: UnsentMessage? = nil,
        removedPhotos: [String] = [], lostPhotos: [String] = []
    ) {
        self.text = text
        self.photos = photos
        self.photosNamed = photosNamed
        self.unsent = unsent
        self.removedPhotos = removedPhotos
        self.lostPhotos = lostPhotos
    }

    public var isEmpty: Bool {
        text.isEmpty && photos.isEmpty && unsent == nil && removedPhotos.isEmpty && lostPhotos.isEmpty
    }

    /// Whether the composer holds just what the message says.
    private func holds(_ message: UnsentMessage) -> Bool {
        message.body == text.trimmingCharacters(in: .whitespacesAndNewlines) && message.uploads == photos.map(\.uploadID)
    }

    /// This draft, begun while `older` could not be read, with nothing of either lost. An unsent
    /// message the older one held is kept apart from what was written since.
    public func merging(older: SavedDraft) -> SavedDraft {
        guard !older.isEmpty else { return self }
        guard !isEmpty else { return older }
        var merged = older
        if var message = older.unsent, unsent == nil, !message.isSeparate, older.holds(message), !text.isEmpty || !photos.isEmpty {
            message.isSeparate = true
            merged.unsent = message
            merged.text = text
        } else if var message = unsent, message.id == older.unsent?.id {
            // This draft was already merged with the older one.
            message.mayBeStored = message.mayBeStored || older.unsent?.mayBeStored == true
            merged.unsent = message
            merged.text = text
        } else {
            merged.unsent = older.unsent ?? unsent
            merged.text = older.text.joined(with: text)
        }
        let known = Set(older.photos.map(\.id))
        for photo in photos where !known.contains(photo.id) {
            // A message's photos have names of their own, and one not yet sent can take another.
            merged.photosNamed += 1
            let name = older.photos.contains { $0.name == photo.name } ? "Photo \(merged.photosNamed).jpg" : photo.name
            merged.photos.append(Photo(
                id: photo.id, name: name, size: photo.size, addedAt: photo.addedAt, uploadID: photo.uploadID, stored: photo.stored
            ))
        }
        merged.photosNamed = max(merged.photosNamed, photosNamed)
        merged.removedPhotos += removedPhotos
        merged.lostPhotos += lostPhotos
        return merged
    }
}

extension String {
    /// Both texts, the older first.
    fileprivate func joined(with newer: String) -> String {
        // Already joined, when iOS ended the app before the older file was deleted.
        if isEmpty || newer == self || newer.hasPrefix(self + "\n\n") { return newer }
        return newer.isEmpty ? self : self + "\n\n" + newer
    }
}

/// A message the person sent whose arrival the host has not confirmed.
public struct UnsentMessage: Codable, Equatable, Sendable {
    /// The message's id, the same each time it is sent, so the host stores it once.
    public let id: String
    public let recipient: String
    public let body: String
    public let uploads: [String]
    /// The command may have gone out, so the host may hold the message although no reply came.
    /// Set before it goes, and cleared when it certainly did not arrive.
    public var mayBeStored = false
    /// The composer holds the next message, begun while this one was on its way, so this one is
    /// sent or discarded by itself.
    public var isSeparate: Bool

    public init(recipient: String, body: String, uploads: [String], isSeparate: Bool = false) {
        id = UUID().uuidString
        self.isSeparate = isSeparate
        self.recipient = recipient
        self.body = body
        self.uploads = uploads
    }

    public var command: SendCommand { SendCommand(id: id, recipient: recipient, body: body, uploads: uploads) }
}

/// What the person has entered for an Inbox item that is still open.
public struct SavedAnswer: Codable, Equatable, Sendable {
    /// The answer being written in the person's own words.
    public var ownWords: String
    /// An answer sent, in own words or a choice, that the host has not confirmed.
    public var unsent: String?

    public init(ownWords: String = "", unsent: String? = nil) {
        self.ownWords = ownWords
        self.unsent = unsent
    }

    public var isEmpty: Bool { ownWords.isEmpty && unsent == nil }

    /// This answer, begun while `older` could not be read, with the words of both.
    public func merging(older: SavedAnswer) -> SavedAnswer {
        SavedAnswer(ownWords: older.ownWords.joined(with: ownWords), unsent: unsent ?? older.unsent)
    }
}
