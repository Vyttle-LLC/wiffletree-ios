import Foundation
import Observation
import UIKit
import WiffletreeKit

/// A row of the conversation: the human's message, the coordinator's reply, or one burst of
/// agent-to-agent traffic and notices folded into one line (design call 4).
enum ChatEntry: Identifiable {
    case human(Message)
    case reply(Message)
    case activity([Message])

    var id: String {
        switch self {
        case .human(let message), .reply(let message): message.id
        case .activity(let messages): "activity-\(messages[0].id)"
        }
    }

    var messages: [Message] {
        switch self {
        case .human(let message), .reply(let message): [message]
        case .activity(let messages): messages
        }
    }

    /// The conversation's messages in order, each unbroken run of agent messages and notices
    /// folded into one entry.
    static func fold(_ messages: [Message]) -> [ChatEntry] {
        var entries: [ChatEntry] = []
        for message in messages {
            switch message.kind {
            case .human: entries.append(.human(message))
            case .reply: entries.append(.reply(message))
            case .agent, .notice:
                if case .activity(let burst) = entries.last {
                    entries[entries.count - 1] = .activity(burst + [message])
                } else {
                    entries.append(.activity([message]))
                }
            }
        }
        return entries
    }
}

/// A photo in the composer and how much of it the host holds.
struct ComposerPhoto: Identifiable {
    var id = UUID()
    var addedAt = Date()
    var upload: Upload
    /// Nil until decoded, for a photo restored from disk.
    var thumbnail: UIImage?

    fileprivate var saved: SavedDraft.Photo {
        SavedDraft.Photo(id: id, name: upload.name, size: upload.data.count, addedAt: addedAt, uploadID: upload.id, stored: upload.stored)
    }
}

extension UnsentMessage {
    private var photoCount: String? {
        uploads.isEmpty ? nil : uploads.count == 1 ? "1 photo" : "\(uploads.count) photos"
    }

    /// Such as "Look at this · 2 photos".
    var summary: String {
        [body.isEmpty ? nil : body, photoCount].compactMap(\.self).joined(separator: " · ")
    }

    /// Such as "Discard “Look at the tide gauge by the…” and 2 photos?".
    var discardQuestion: String {
        let words = body.split(whereSeparator: \.isWhitespace)
        let start = String(words.prefix(6).joined(separator: " ").prefix(60))
        let text = body.isEmpty ? nil : "“\(start)\(words.count > 6 || start.count == 60 ? "…" : "")”"
        return "Discard \([text, photoCount].compactMap(\.self).joined(separator: " and "))?"
    }
}

/// A message's file references as the host resolved them.
struct MessageFiles {
    /// The message's Markdown with each file it names linked.
    let markdown: String
    /// The linked images, in the order the message names them.
    let images: [String]
    /// Every file the host resolved for the message, which only it may open.
    let paths: Set<String>
}

/// A project's conversation with its coordinator: the messages loaded so far, the running turn's
/// narration, and sending, with photos. `run()` keeps both current from the host's events; the
/// newest page merges into what is loaded, and earlier pages load on request.
@MainActor
@Observable
final class ProjectChat {
    let projectID: String
    /// Oldest first: the newest page and any earlier pages loaded since.
    private(set) var messages: [Message] = []
    /// Whether the host may hold messages older than the loaded ones.
    private(set) var hasEarlier = false
    private(set) var isLoadingEarlier = false
    /// Whether the last "Load earlier" failed; the row offers it again.
    private(set) var earlierFailed = false
    /// The coordinator's latest run; its narration shows while it runs.
    private(set) var turn: StepPage?
    /// Whether the newest messages have loaded once; until then the chat shows it is loading.
    private(set) var hasLoaded = false
    /// Why the newest messages did not load, until they do.
    private(set) var failure: String?
    /// Why the last send failed, until one succeeds, the message turns out to be stored, or the
    /// person discards it or empties the composer; sending again retries it.
    private(set) var sendFailure: String?
    /// The same, when Face ID or the host's check had a part in it: what happened, and what a tap does next.
    private(set) var faceIDFailure: FaceIDLine?
    /// The tap needed this iPhone's key, and iOS no longer gives it.
    var isShowingLostKey = false
    /// The last send's answer was lost: the message goes once more by itself when the connection is back.
    @ObservationIgnored private var resendsWhenBack = false
    /// The message whose answer was lost is going again, with no tap.
    private(set) var isResendingByItself = false
    private(set) var isSending = false
    /// The message a previous launch did not see arrive is back in the composer. It goes only
    /// when the person sends it.
    private(set) var isRestoredUnsent = false
    var draft = "" {
        didSet { if draft != oldValue { save() } }
    }
    /// Photos to send with the draft, in the order chosen.
    private(set) var photos: [ComposerPhoto] = []
    /// Photos chosen but still being converted; Send waits for them.
    private(set) var converting = 0
    /// Names of photos removed from the draft to make room, until the person dismisses it.
    private(set) var removedPhotos: [String] = []
    /// Names of photos whose files were gone, until the person dismisses it.
    private(set) var lostPhotos: [String] = []
    /// A draft this version did not understand was deleted to make room, until the person
    /// dismisses it.
    private(set) var hasLostDraft = false
    /// An earlier draft may be on disk that iOS does not let be read yet.
    private(set) var hasUnreadDraft = false
    /// How often the composer's text changed other than by typing, so dictation, which repeats what
    /// was there when it began, neither writes over it nor brings back what was sent.
    private(set) var rewrites = 0
    /// The message the person asked to discard and has not confirmed.
    private(set) var discarding: UnsentMessage?
    /// Thumbnails of sent attachments and linked images by path, as far as they have loaded; only
    /// the latest `thumbnailLimit` are kept.
    private(set) var thumbnails: [String: UIImage] = [:]
    /// Images that could not be read, shown by name instead.
    private(set) var unreadable: Set<String> = []
    /// Messages' file links by message id, once the host has said which references are files.
    private(set) var fileLinks: [String: MessageFiles] = [:]

    @ObservationIgnored private let host: LiveHost
    /// How many messages one read asks for.
    @ObservationIgnored private let pageSize: Int
    /// Names photos uniquely within a message, which the host requires.
    @ObservationIgnored private var photosNamed = 0
    /// The message being sent, or whose arrival the host has not confirmed. Retrying the same
    /// message reuses its id, so the host stores it once; a changed message gets a new id, which
    /// the host requires.
    private var unsent: UnsentMessage?
    /// The composer is being filled from what is saved, so there is nothing to save.
    @ObservationIgnored private var isComposing = false
    /// The newest sequence the last newest page held. A sent message shows before any page holds
    /// it, so it never counts towards whether a page reaches back to the loaded history.
    @ObservationIgnored private var newestPaged: Int64?
    /// The thumbnails' paths, oldest first, so the oldest go first.
    @ObservationIgnored private var thumbnailOrder: [String] = []

    /// - Parameter pageSize: The host's largest page by default, as the desktop reads.
    init(host: LiveHost, projectID: String, pageSize: Int = 100) {
        self.host = host
        self.projectID = projectID
        self.pageSize = pageSize
        restore()
    }

    var overview: ProjectOverview? { host.snapshot?.overview(of: projectID, ready: host.ready) }
    var coordinator: Session? { overview?.coordinator }
    var entries: [ChatEntry] { ChatEntry.fold(messages) }

    /// Nothing has loaded and the host is not connected, so the chat waits for it.
    var isWaitingForHost: Bool { !hasLoaded && !host.isConnected }

    /// What the coordinator has said so far in a turn that is still running.
    var liveNarration: [Step] {
        guard let turn, turn.running else { return [] }
        return turn.narration
    }

    var canSend: Bool {
        hasSomethingToSend && converting == 0 && !isSending && sendBlock == nil && separateUnsent == nil
    }

    var hasSomethingToSend: Bool { !body.isEmpty || !photos.isEmpty }

    /// Sends once more, with no tap, a message whose answer was lost, now that the connection is
    /// back. It never prompts: one that needs Face ID stays unsent, saying so.
    /// Exactly the message whose answer was lost, by its id, body, recipient and uploads: one
    /// edited since, or with photos added, is the person's to send.
    private func resendByItself() async {
        guard resendsWhenBack else { return }
        resendsWhenBack = false
        guard !isSending, let message = unsent, message.mayBeStored, message.recipient == coordinator?.id,
              message.isSeparate || isInComposer(message)
        else { return }
        isSending = true
        isResendingByItself = true
        defer {
            isSending = false
            isResendingByItself = false
        }
        sendFailure = nil
        faceIDFailure = nil
        do {
            try await deliver(message, tap: .withoutPrompt())
        } catch {
            if settleIfStored() { return }
            faceIDFailure = FaceIDLine(failure: error, ask: .message, host: host.name)
            sendFailure = faceIDFailure?.title ?? host.failureText(error)
            save()
        }
    }

    /// Whether a tap on Retry, or on an unsent message's Send, sends it.
    var canRetry: Bool { separateUnsent == nil ? canSend : !isSending && sendBlock == nil }

    /// Why nothing can be sent now.
    var sendBlock: String? {
        if host.level == .viewOnly { return host.level.explanation }
        if !host.isConnected { return "Not connected to \(host.name)." }
        if coordinator == nil { return "Waiting for \(host.name) to say what it's working on." }
        if hasUnreadDraft { return "An earlier draft can't be read until this iPhone is unlocked." }
        if strandedUnsent != nil {
            return "This message may already have arrived, and its coordinator is gone, so it can't be sent again. Discard it to send another."
        }
        return nil
    }

    /// An unsent message that may have arrived at a coordinator the project no longer has. The host
    /// refuses it there, and sending it to the new one could post it twice.
    var strandedUnsent: UnsentMessage? {
        guard let unsent, unsent.mayBeStored, !isSending, let coordinator, unsent.recipient != coordinator.id else { return nil }
        return unsent
    }

    /// The unsent message that is no longer in the composer, which holds the next one. The next
    /// one waits until it is sent or discarded.
    var separateUnsent: UnsentMessage? { unsent.flatMap { $0.isSeparate ? $0 : nil } }

    /// The photos of the message in the composer.
    var composerPhotos: [ComposerPhoto] {
        guard let separateUnsent else { return photos }
        return photos.filter { !separateUnsent.uploads.contains($0.upload.id) }
    }

    /// Whether the host takes photos from this iPhone: it offers uploads and lets it make changes.
    var canAttach: Bool {
        host.capabilities.contains("uploads") && host.level == .control
    }

    /// How much of the photos the host holds while sending them, from 0 to 1.
    var uploadProgress: Double? {
        let photos = photos.filter { unsent?.uploads.contains($0.upload.id) == true }
        guard isSending, !photos.isEmpty else { return nil }
        let total = photos.reduce(0) { $0 + $1.upload.data.count }
        let stored = photos.reduce(0) { $0 + $1.upload.stored }
        return total == 0 ? 1 : Double(stored) / Double(total)
    }

    private var body: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Loads and converts each chosen photo off the main actor, attaching them in the order chosen.
    func attach(_ loads: [@Sendable () async -> Photo?]) async {
        converting += loads.count
        for load in loads {
            if let photo = await Task.detached(operation: load).value { attach(photo) }
            converting -= 1
        }
    }

    func attach(_ photo: Photo) {
        photosNamed += 1
        photos.append(ComposerPhoto(upload: Upload(name: "Photo \(photosNamed).jpg", data: photo.jpeg), thumbnail: photo.thumbnail))
        save()
    }

    func remove(_ photoID: UUID) {
        guard !isSending else { return }
        photos.removeAll { $0.id == photoID }
        save()
    }

    /// Loads the conversation, then follows the host's events until the task is cancelled.
    func run() async {
        let events = host.events()
        await reloadAll()
        await resendByItself()
        for await event in events {
            switch event.kind {
            case .steps(let sessions) where sessions.contains(coordinator?.id ?? ""):
                await refreshTurn()
            case .state:
                await reloadMessages()
            case .resync:
                await reloadAll()
            default:
                break
            }
        }
    }

    /// Puts a question in the composer, unsent, after what is already typed there, unless the
    /// draft's last block already asks it. A message there that may have arrived is kept apart, so
    /// it doesn't go again with the question.
    func addToDraft(_ question: String) {
        guard body.components(separatedBy: "\n\n").last?.contains(question) != true else { return }
        // Its words may be none, when it is only photos.
        if !isSending, var message = unsent, message.mayBeStored, isInComposer(message) {
            message.isSeparate = true
            unsent = message
            rewrite(question)
        } else {
            rewrite(body.isEmpty ? question : "\(draft)\n\n\(question)")
        }
    }

    /// Uploads the photos the host does not hold yet, then sends the draft naming them. The
    /// message shows as soon as the host stores it; the reply follows with the turn it starts.
    /// After a failure, sending again resumes where it stopped. A message whose place in the
    /// composer the next one has taken goes by itself. Called only for a tap.
    func send() async {
        // The one tap this send is, for the message and its photos alike.
        await send(tap: ControlTap(reason: "Face ID to send to \(overview?.project.name ?? host.name)"))
    }

    private func send(tap: ControlTap) async {
        guard canRetry, let coordinator else { return }
        isSending = true
        defer { isSending = false }
        resendsWhenBack = false
        sendFailure = nil
        faceIDFailure = nil
        isRestoredUnsent = false
        do {
            let message = prepareMessage(to: coordinator)
            do {
                try await deliver(message, tap: tap)
            } catch let error as ConnectionError where error.isUploadGone {
                try await deliver(startOver(message, to: coordinator), tap: tap)
            }
        } catch {
            if settleIfStored() { return }
            faceIDFailure = FaceIDLine(failure: error, ask: .message, host: host.name)
            isShowingLostKey = error as? ControlKeyError == .lost
            sendFailure = faceIDFailure?.title ?? (error as? SendProblem)?.text ?? host.failureText(error)
            // Its answer was lost: the host stores it once by its id, so it goes again by itself.
            resendsWhenBack = mayHaveArrived(error) && unsent?.mayBeStored == true
            let left = ifNotSent()
            unsent = left.unsent
            rewrite(left.text)
            save()
        }
    }

    /// The unsent message and the composer's text should the send not succeed. Emptied while the
    /// message was on its way, the composer takes the words back; holding more, it keeps that as
    /// the next message.
    private func ifNotSent() -> (unsent: UnsentMessage?, text: String) {
        guard var message = unsent, !message.isSeparate else { return (unsent, draft) }
        let hasMorePhotos = photos.contains { !message.uploads.contains($0.upload.id) }
        if hasMorePhotos || (!body.isEmpty && body != message.body) {
            message.isSeparate = true
            return (message, draft(without: message))
        }
        return (message, body.isEmpty ? message.body : draft)
    }

    /// Asks whether to discard the unsent message, which is the only way to send another while it
    /// is separate or stranded.
    func askToDiscard() {
        discarding = separateUnsent ?? strandedUnsent
    }

    func keepUnsent() {
        discarding = nil
    }

    /// Drops the unsent message the person was asked about. One edited since in the composer stays
    /// there, as a message of its own.
    func confirmDiscard() {
        guard let message = discarding, message.id == unsent?.id, !isSending else { return }
        discarding = nil
        if message.isSeparate || isInComposer(message) {
            if !message.isSeparate { rewrite("") }
            photos.removeAll { message.uploads.contains($0.upload.id) }
        } else {
            renewUploads(message.uploads)
        }
        unsent = nil
        sendFailure = nil
        faceIDFailure = nil
        isRestoredUnsent = false
        save()
        Task { try? await persist() }
    }

    /// A failure to send in words that say more than the error.
    private struct SendProblem: Error {
        let text: String
    }

    /// The unsent message when it is separate or the composer still holds it, under the same id
    /// unless it certainly did not arrive and the coordinator changed. Else a new one.
    private func prepareMessage(to coordinator: Session) -> UnsentMessage {
        if let unsent {
            if isInComposer(unsent), unsent.mayBeStored || unsent.recipient == coordinator.id { return unsent }
            if unsent.isSeparate {
                if unsent.mayBeStored || unsent.recipient == coordinator.id { return unsent }
                let message = UnsentMessage(recipient: coordinator.id, body: unsent.body, uploads: unsent.uploads, isSeparate: true)
                self.unsent = message
                return message
            }
            // Uploads belong to the message that used them, so an edited one cannot name them.
            if unsent.mayBeStored { renewUploads(unsent.uploads) }
        }
        let message = UnsentMessage(recipient: coordinator.id, body: body, uploads: photos.map(\.upload.id))
        unsent = message
        return message
    }

    private func isInComposer(_ message: UnsentMessage) -> Bool {
        message.body == body && message.uploads == photos.map(\.upload.id)
    }

    /// The same message under a new id with new uploads, once the host has said it does not hold
    /// the uploads and so not the message either.
    private func startOver(_ message: UnsentMessage, to coordinator: Session) -> UnsentMessage {
        let renewed = renewUploads(message.uploads)
        let message = UnsentMessage(
            recipient: coordinator.id, body: message.body, uploads: message.uploads.compactMap { renewed[$0] },
            isSeparate: message.isSeparate
        )
        unsent = message
        return message
    }

    /// Starts the uploads again under new ids, and answers each one's new id.
    @discardableResult
    private func renewUploads(_ ids: [String]) -> [String: String] {
        var renewed: [String: String] = [:]
        for index in photos.indices where ids.contains(photos[index].upload.id) {
            let old = photos[index].upload
            photos[index].upload = Upload(name: old.name, data: old.data)
            renewed[old.id] = photos[index].upload.id
        }
        return renewed
    }

    /// Writes the message down before anything of it goes out, and again before the command does,
    /// so a retry after iOS ended the app knows that the host may hold it. One that may have
    /// arrived goes again unchanged: its photos were all uploaded. Only its first send can show
    /// that it did not arrive, since a later one says nothing of those before it.
    private func deliver(_ message: UnsentMessage, tap: ControlTap) async throws {
        try await persist()
        if message.mayBeStored {
            settle(try await host.connection.request(message.command, from: tap))
            return
        }
        try await uploadPhotos(of: message, tap: tap)
        unsent?.mayBeStored = true
        do {
            try await persist()
            settle(try await host.connection.request(message.command, from: tap))
        } catch {
            if (error as? ConnectionError)?.mayHaveArrived != true { unsent?.mayBeStored = false }
            throw error
        }
    }

    private func uploadPhotos(of message: UnsentMessage, tap: ControlTap) async throws {
        let uploader = Uploader(connection: host.connection, tap: tap)
        for photo in photos where message.uploads.contains(photo.upload.id) && !photo.upload.isComplete {
            do {
                let uploaded = try await uploader.send(photo.upload) { @MainActor upload in self.update(upload) }
                update(uploaded)
            } catch let error as ConnectionError where error.isUploadGone {
                throw error
            } catch where FaceIDLine(failure: error, ask: .message, host: host.name) != nil {
                throw error
            } catch {
                throw SendProblem(text: "Couldn't upload \(photo.upload.name): \(host.failureText(error))")
            }
        }
    }

    /// The host holds the unsent message: shows it and takes it out of the composer, leaving what
    /// was typed or attached since.
    private func settle(_ sent: Message) {
        guard let message = unsent else { return }
        let thumbnails = message.uploads.map { id in photos.first { $0.upload.id == id }?.thumbnail }
        // One not decoded yet, or removed since, is fetched from the host instead.
        for case let (thumbnail?, attachment) in zip(thumbnails, sent.attachments) { keep(thumbnail, of: attachment.path) }
        if message.isSeparate || isSending || isInComposer(message) {
            if !message.isSeparate { rewrite(draft(without: message)) }
            photos.removeAll { message.uploads.contains($0.upload.id) }
        } else {
            // One edited since it failed is a message of its own, and stays whole. The host has used
            // up the uploads its photos had.
            renewUploads(message.uploads)
        }
        if photos.isEmpty { photosNamed = 0 }
        unsent = nil
        sendFailure = nil
        faceIDFailure = nil
        isRestoredUnsent = false
        if !messages.contains(where: { $0.id == sent.id }) { messages.append(sent) }
        save()
        Task { try? await persist() }
    }

    /// Settles the unsent message when the conversation shows it, its reply having been lost.
    @discardableResult
    private func settleIfStored() -> Bool {
        guard let unsent, let stored = messages.first(where: { $0.id == unsent.id }) else { return false }
        settle(stored)
        return true
    }

    // MARK: - Saving

    private var draftKey: DraftKey? {
        host.paired.map { DraftKey(host: $0.id, projectID: projectID) }
    }

    /// Keeps what the composer holds, to be written shortly. An emptied composer drops the unsent
    /// message from disk, unless it is separate. While a message is on its way, what is written is
    /// what to find should it not arrive.
    private func save() {
        guard !isComposing else { return }
        let isEmptied = body.isEmpty && photos.isEmpty && !isSending && separateUnsent == nil && strandedUnsent == nil
        if isEmptied {
            sendFailure = nil
            faceIDFailure = nil
            isRestoredUnsent = false
        }
        guard let drafts = host.drafts, let draftKey else { return }
        let left = isSending ? ifNotSent() : (unsent: unsent, text: draft)
        let saved = SavedDraft(
            text: left.text, photos: photos.map(\.saved), photosNamed: photosNamed,
            unsent: isEmptied ? nil : left.unsent, removedPhotos: removedPhotos, lostPhotos: lostPhotos
        )
        drafts.update(saved, of: draftKey, photos: Dictionary(photos.map { ($0.id, $0.upload.data) }) { first, _ in first })
    }

    /// Writes what the composer holds now. A message not on disk must not be sent, since a retry
    /// after iOS ended the app could post it twice.
    private func persist() async throws {
        guard !host.isStopped else { throw ConnectionError.closed }
        guard let drafts = host.drafts, let draftKey else { return }
        save()
        guard await drafts.save(draftKey) else {
            throw SendProblem(text: "Couldn't save the message on this iPhone, so it wasn't sent.")
        }
    }

    /// Puts back what a previous launch left in the composer, sending nothing.
    private func restore() {
        guard let drafts = host.drafts, let draftKey else { return }
        compose(drafts.draft(of: draftKey), from: drafts, of: draftKey)
        drafts.observe(draftKey, onRemoved: { [weak self] photo in self?.removed(photo) }, onMerged: { [weak self] in self?.merged() })
    }

    /// Shows what is saved, sending nothing and saving only what turned out to be lost.
    private func compose(_ saved: SavedDraft, from drafts: DraftStore, of key: DraftKey) {
        isComposing = true
        defer { isComposing = false }
        hasUnreadDraft = drafts.hasUnread(key)
        hasLostDraft = drafts.hasRemovedAside(of: key)
        removedPhotos = saved.removedPhotos
        lostPhotos = saved.lostPhotos
        photosNamed = saved.photosNamed
        let shown = Dictionary(photos.map { ($0.id, $0) }) { first, _ in first }
        photos = saved.photos.compactMap { photo in
            guard let data = shown[photo.id]?.upload.data ?? drafts.photo(photo.id, of: key) else {
                lostPhotos.append(photo.name)
                return nil
            }
            let upload = Upload(id: photo.uploadID, name: photo.name, data: data, stored: photo.stored)
            return ComposerPhoto(id: photo.id, addedAt: photo.addedAt, upload: upload, thumbnail: shown[photo.id]?.thumbnail)
        }
        unsent = saved.unsent
        draft = saved.text
        // Without one of its photos the composer no longer holds the message, which must still go
        // again unchanged.
        if var message = unsent, !message.isSeparate, message.body == body, photos.count < saved.photos.count,
           message.uploads == saved.photos.map(\.uploadID) {
            message.isSeparate = true
            unsent = message
            draft = ""
        }
        isRestoredUnsent = unsent.map { $0.isSeparate || isInComposer($0) } ?? false
        Task { await decodeThumbnails() }
    }

    /// An earlier draft that could not be read before can be now, or nothing was there.
    private func merged() {
        guard let drafts = host.drafts, let draftKey else { return }
        rewrites += 1
        compose(drafts.draft(of: draftKey), from: drafts, of: draftKey)
    }

    private func removed(_ photo: SavedDraft.Photo) {
        photos.removeAll { $0.id == photo.id }
        removedPhotos.append(photo.name)
    }

    /// What was lost of the draft and why, until the person dismisses it.
    var losses: [String] {
        var losses: [String] = []
        if !removedPhotos.isEmpty {
            losses.append("Removed to make room for newer unsent photos: \(removedPhotos.formatted(.list(type: .and)))")
        }
        if !lostPhotos.isEmpty { losses.append("Couldn't read \(lostPhotos.formatted(.list(type: .and)))") }
        if hasLostDraft { losses.append("Removed to make room: an earlier draft this version couldn't read") }
        return losses
    }

    func dismissLosses() {
        removedPhotos = []
        lostPhotos = []
        hasLostDraft = false
        if let draftKey { host.drafts?.forgetRemovedAside(of: draftKey) }
        save()
    }

    private func decodeThumbnails() async {
        for photo in photos where photo.thumbnail == nil {
            let data = photo.upload.data
            let thumbnail = await Task.detached { Photo.thumbnail(of: data) }.value
            if let thumbnail, let index = photos.firstIndex(where: { $0.id == photo.id }) { photos[index].thumbnail = thumbnail }
        }
    }

    /// What was added to the composer while the message was on its way: all of it when the message
    /// is no longer at its start.
    private func draft(without message: UnsentMessage) -> String {
        guard !message.body.isEmpty, body.hasPrefix(message.body) else { return draft }
        return body.dropFirst(message.body.count).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Changes the composer's text other than by typing.
    private func rewrite(_ text: String) {
        guard text != draft else { return }
        rewrites += 1
        draft = text
    }

    /// Fetches the thumbnail of an image on the host, a sent attachment or a linked file, from a
    /// host that serves files, unless it is kept already. Only the host refusing it or bytes that
    /// are no image make it unreadable; a dropped connection leaves it to be tried again.
    func loadThumbnail(of path: String) async {
        guard thumbnails[path] == nil, !unreadable.contains(path), host.isConnected else { return }
        guard host.capabilities.contains("files") else {
            unreadable.insert(path)
            return
        }
        let contents: FileContents
        do {
            contents = try await host.connection.request(ReadFileCommand(path: path, maxBytes: Self.thumbnailSourceLimit))
        } catch ConnectionError.commandFailed {
            unreadable.insert(path)
            return
        } catch {
            return
        }
        guard let image = contents.bytes.flatMap(Photo.thumbnail(of:)) else {
            unreadable.insert(path)
            return
        }
        keep(image, of: path)
    }

    /// The largest image the conversation fetches to show.
    private static let thumbnailSourceLimit = 10 * 1024 * 1024
    /// Enough thumbnails for the messages on screen and a little scrolling.
    private static let thumbnailLimit = 40

    private func keep(_ thumbnail: UIImage, of path: String) {
        thumbnails[path] = thumbnail
        thumbnailOrder.removeAll { $0 == path }
        thumbnailOrder.append(path)
        while thumbnailOrder.count > Self.thumbnailLimit {
            thumbnails[thumbnailOrder.removeFirst()] = nil
        }
    }

    /// Asks the host which of a message's references are files, in one request, and links them.
    /// Only files the host finds become links, and never one that would run when opened. Asked
    /// again the next time the message shows when the host could not answer.
    func resolveFiles(of message: Message) async {
        guard fileLinks[message.id] == nil, host.capabilities.contains("files") else { return }
        let references = FileLinks.references(in: message.body)
        guard !references.isEmpty,
              let resolved = try? await host.connection.request(ResolvePathsCommand(references: references, bases: linkBases(of: message)))
        else { return }
        var files: [String: String] = [:]
        for case let (reference, file?) in zip(references, resolved) where !file.runsWhenOpened {
            files[reference] = file.path
        }
        var images: [String] = []
        for reference in references {
            if let path = files[reference], FileLinks.isImage(path), !images.contains(path) { images.append(path) }
        }
        fileLinks[message.id] = MessageFiles(
            markdown: FileLinks.linked(message.body, files: files), images: images, paths: Set(files.values)
        )
    }

    /// The host path a tapped link opens: only a file the host resolved for a message, never a
    /// file link a message wrote itself, which skipped resolving and the check for files that run.
    func openablePath(of url: URL) -> String? {
        guard let path = FileLinks.path(of: url), fileLinks.values.contains(where: { $0.paths.contains(path) }) else { return nil }
        return path
    }

    /// Where a message's relative references resolve, as the desktop has it: its sender's ticket
    /// worktree or directory, then the project's home. The human's resolve as the coordinator's.
    private func linkBases(of message: Message) -> [String] {
        guard let snapshot = host.snapshot else { return [] }
        let runtime = (message.sender ?? coordinator?.id).flatMap(snapshot.runtime(of:))
        let home = snapshot.projects.first { $0.id == projectID }?.home
        return [runtime?.workdir ?? runtime?.directory, home].compactMap(\.self)
    }

    /// Reads a file from the host into a temporary copy to show, at most as large as the host
    /// serves. The copy goes with `removeCopy(_:)`.
    func copy(of path: String) async throws -> URL {
        let contents = try await host.connection.request(ReadFileCommand(path: path, maxBytes: Upload.sizeLimit))
        try Task.checkCancellation()
        guard let bytes = contents.bytes else { throw ConnectionError.unexpectedMessage("the contents of \(path)") }
        return try copy(of: path, holding: bytes)
    }

    /// A temporary copy of the file at `path` holding `bytes`, which goes with `removeCopy(_:)`.
    func copy(of path: String, holding bytes: Data) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Opened/\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: (path as NSString).lastPathComponent)
        try bytes.write(to: copy, options: .completeFileProtection)
        return copy
    }

    /// A reader of the web page at `path` and the files it links to, for one viewer. Every project
    /// home and agent's folder on the host bounds it, so a page stays within whichever holds it.
    func pageReader(opening path: String) -> HostPageReader {
        let homes = host.snapshot?.projects.map(\.home) ?? []
        let folders = host.snapshot?.runtimes.flatMap { [$0.workdir, $0.directory] } ?? []
        let scope = HostPage.Scope(opening: path, bases: (homes + folders).compactMap(\.self))
        return HostPageReader(scope: scope, maxBytes: Upload.sizeLimit) { [host] in
            try await host.connectionForPages
        }
    }

    func removeCopy(_ copy: URL) {
        try? FileManager.default.removeItem(at: copy.deletingLastPathComponent())
    }

    private func update(_ upload: Upload) {
        guard let index = photos.firstIndex(where: { $0.upload.id == upload.id }) else { return }
        photos[index].upload = upload
        save()
    }

    /// The page of messages before the oldest loaded one, added above it.
    func loadEarlier() async {
        guard hasEarlier, !isLoadingEarlier, let oldest = messages.first else { return }
        guard let coordinator else { return }
        isLoadingEarlier = true
        defer { isLoadingEarlier = false }
        do {
            let page = try await host.connection.request(MessagesCommand(sessionID: coordinator.id, before: oldest.sequence, limit: pageSize))
            earlierFailed = false
            // A newest page that landed meanwhile may have replaced what this page continues.
            guard messages.first?.id == oldest.id else { return }
            messages = page + messages
            hasEarlier = page.count == pageSize
        } catch {
            earlierFailed = true
        }
    }

    /// The newest messages and the whole latest turn: on opening, after events were lost, and
    /// when the person retries a failed load.
    func reloadAll() async {
        await reloadMessages()
        guard let coordinator else { return }
        if let latest = try? await host.connection.request(StepsCommand(sessionID: coordinator.id)) { turn = latest }
    }

    /// The newest page, merged into what is loaded. Only this read sets or clears `failure`; a
    /// failure while the host is disconnected is the connection's, which the host header shows.
    private func reloadMessages() async {
        guard let coordinator else { return }
        do {
            mergeNewest(try await host.connection.request(MessagesCommand(sessionID: coordinator.id, limit: pageSize)))
            hasLoaded = true
            failure = nil
        } catch {
            if host.isConnected { failure = error.localizedDescription }
        }
    }

    /// Takes the newest page as the truth from its oldest message on, keeping the loaded messages
    /// before it and whether earlier ones remain. Otherwise the page starts the history again:
    /// short of full it holds the whole conversation; full, it does not reach back to what pages
    /// held, so "Load earlier" fills the gap.
    private func mergeNewest(_ page: [Message]) {
        if let first = page.first, page.count == pageSize, let newestPaged, newestPaged >= first.sequence {
            messages = messages.filter { $0.sequence < first.sequence } + page
        } else {
            messages = page
            hasEarlier = page.count == pageSize
        }
        newestPaged = page.last?.sequence
        if !isSending { settleIfStored() }
    }

    /// Only the steps changed since the turn last read, merged into it. A failed read waits for
    /// the next steps event, leaving the turn as it was.
    private func refreshTurn() async {
        guard let coordinator,
              let newer = try? await host.connection.request(StepsCommand(sessionID: coordinator.id, after: turn?.revision ?? 0))
        else { return }
        turn = turn.map { $0.merging(newer) } ?? newer
    }
}
