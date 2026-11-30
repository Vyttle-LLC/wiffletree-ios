import Foundation
import WiffletreeKit

/// The paired hosts' drafts and unsent answers: held in memory, and written to disk shortly after
/// they change, so typing never waits for the disk.
@MainActor
final class DraftStore {
    /// The most the unsent photos of every host may take.
    static let photoLimit = 100 * 1024 * 1024

    private enum Item: Hashable {
        case draft(DraftKey)
        case answer(KeyID, String)
    }

    private let files: DraftFiles
    private let limit: Int
    private let delay: Duration
    private var drafts: [DraftKey: SavedDraft]
    private var answers: [KeyID: [String: SavedAnswer]]
    /// What has changed since it was last written.
    private var changed: Set<Item> = []
    private var timer: Task<Void, Never>?
    /// Photos not known to be on disk.
    private var unwritten: [DraftKey: [UUID: Data]] = [:]
    /// The open conversations, told when a photo of theirs is removed to make room.
    private var onRemoved: [DraftKey: (SavedDraft.Photo) -> Void] = [:]
    /// The open conversations and Inboxes, told when what they show was merged with what could not
    /// be read before.
    private var onMerged: [DraftKey: () -> Void] = [:]
    private var onAnswersMerged: [KeyID: () -> Void] = [:]
    /// How much the files this version does not understand take.
    private var asideSize = 0

    init(files: DraftFiles = DraftFiles(), photoLimit: Int = DraftStore.photoLimit, delay: Duration = .milliseconds(500)) {
        self.files = files
        self.limit = photoLimit
        self.delay = delay
        let contents = files.read()
        drafts = contents.drafts
        answers = contents.answers
        asideSize = files.asideSize
        makeRoom()
    }

    /// Reads again what iOS would not let be read before, and merges it with what was written
    /// since.
    func readAgain() {
        guard files.hasUnread else { return }
        let unread = Set(onMerged.keys.filter(files.hasUnread))
        let contents = files.read()
        for (key, older) in contents.drafts {
            drafts[key] = draft(of: key).merging(older: older)
            mark(.draft(key))
        }
        for (host, older) in contents.answers {
            for (item, answer) in older {
                answers[host, default: [:]][item] = (answers[host]?[item] ?? SavedAnswer()).merging(older: answer)
                mark(.answer(host, item))
            }
            onAnswersMerged[host]?()
        }
        for key in unread.union(contents.drafts.keys) { onMerged[key]?() }
        asideSize = files.asideSize
        makeRoom()
    }

    // MARK: - Conversations

    func draft(of key: DraftKey) -> SavedDraft {
        drafts[key] ?? SavedDraft()
    }

    func photo(_ id: UUID, of key: DraftKey) -> Data? {
        unwritten[key]?[id] ?? files.photo(id, of: key)
    }

    func observe(_ key: DraftKey, onRemoved: @escaping (SavedDraft.Photo) -> Void, onMerged: @escaping () -> Void) {
        self.onRemoved[key] = onRemoved
        self.onMerged[key] = onMerged
    }

    /// Whether the project may have an earlier draft that cannot be read yet.
    func hasUnread(_ key: DraftKey) -> Bool {
        files.hasUnread(key)
    }

    /// Whether a draft of the project's that this version did not understand was deleted to make
    /// room, until the person has been told.
    func hasRemovedAside(of key: DraftKey) -> Bool {
        files.hasRemovedAside(of: key)
    }

    func forgetRemovedAside(of key: DraftKey) {
        files.forgetRemovedAside(of: key)
    }

    /// - Parameter photos: The bytes of the draft's photos.
    func update(_ draft: SavedDraft, of key: DraftKey, photos: [UUID: Data]) {
        let known = Set(self.draft(of: key).photos.map(\.id))
        drafts[key] = draft.isEmpty ? nil : draft
        for photo in draft.photos where !known.contains(photo.id) { unwritten[key, default: [:]][photo.id] = photos[photo.id] }
        unwritten[key] = unwritten[key]?.filter { id, _ in draft.photos.contains { $0.id == id } }
        mark(.draft(key))
        makeRoom()
    }

    /// Writes the conversation's draft now; false when it could not be written.
    func save(_ key: DraftKey) async -> Bool {
        await write(.draft(key))
    }

    /// Removes files set aside, then the oldest photos over the limit, but none an unsent message
    /// names: a retry must name the same ones. A new photo is in no unsent message, so the limit
    /// always holds for what could be read.
    private func makeRoom() {
        var excess = drafts.values.flatMap(\.photos).reduce(0) { $0 + $1.size } - limit
        if asideSize > 0, excess + asideSize > 0 {
            files.trimAside(to: max(0, -excess))
            asideSize = files.asideSize
        }
        guard excess > 0 else { return }
        let removable = drafts.flatMap { key, draft in
            draft.photos.filter { draft.unsent?.uploads.contains($0.uploadID) != true }.map { (key: key, photo: $0) }
        }
        for (key, photo) in removable.sorted(by: { $0.photo.addedAt < $1.photo.addedAt }) where excess > 0 {
            excess -= photo.size
            drafts[key]?.photos.removeAll { $0.id == photo.id }
            drafts[key]?.removedPhotos.append(photo.name)
            unwritten[key]?[photo.id] = nil
            mark(.draft(key))
            onRemoved[key]?(photo)
        }
    }

    // MARK: - Inbox

    func answers(on host: KeyID) -> [String: SavedAnswer] {
        answers[host] ?? [:]
    }

    func update(_ answer: SavedAnswer, to item: String, on host: KeyID) {
        answers[host, default: [:]][item] = answer.isEmpty ? nil : answer
        mark(.answer(host, item))
    }

    func observeAnswers(on host: KeyID, onMerged: @escaping () -> Void) {
        onAnswersMerged[host] = onMerged
    }

    /// Writes the Inbox item's answer now.
    func saveAnswer(to item: String, on host: KeyID) async {
        _ = await write(.answer(host, item))
    }

    // MARK: - Hosts

    /// The host's screens are gone: none is told of removed photos or of what was merged.
    func stopObserving(_ host: KeyID) {
        onRemoved = onRemoved.filter { $0.key.host != host }
        onMerged = onMerged.filter { $0.key.host != host }
        onAnswersMerged[host] = nil
    }

    /// Forgets and deletes everything written for a host.
    func remove(_ host: KeyID) {
        stopObserving(host)
        drafts = drafts.filter { $0.key.host != host }
        unwritten = unwritten.filter { $0.key.host != host }
        answers[host] = nil
        changed = changed.filter {
            switch $0 {
            case .draft(let key): key.host != host
            case .answer(let id, _): id != host
            }
        }
        files.remove(host)
    }

    // MARK: - Writing

    /// Writes everything that changed now, such as when the app leaves the foreground.
    func saveAll() {
        timer?.cancel()
        timer = nil
        for item in changed { write(item) { _ in } }
    }

    private func mark(_ item: Item) {
        changed.insert(item)
        guard timer == nil else { return }
        timer = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { self?.saveAll() }
        }
    }

    private func write(_ item: Item) async -> Bool {
        await withCheckedContinuation { continuation in
            write(item) { continuation.resume(returning: $0) }
        }
    }

    /// What could not be written stays changed, for the next save.
    private func write(_ item: Item, completion: @escaping @MainActor (Bool) -> Void) {
        changed.remove(item)
        switch item {
        case .draft(let key):
            let photos = unwritten[key] ?? [:]
            files.write(draft(of: key), of: key, photos: photos) { written in
                Task { @MainActor in
                    if written {
                        self.unwritten[key] = self.unwritten[key]?.filter { photos[$0.key] == nil }
                    } else {
                        self.changed.insert(item)
                    }
                    completion(written)
                }
            }
        case .answer(let host, let id):
            files.write(answers(on: host)[id] ?? SavedAnswer(), to: id, on: host) { written in
                Task { @MainActor in
                    if !written { self.changed.insert(item) }
                    completion(written)
                }
            }
        }
    }
}
