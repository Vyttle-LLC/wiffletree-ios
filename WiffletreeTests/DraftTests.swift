import Foundation
import Synchronization
import Testing
import UIKit
import WiffletreeKit
@testable import Wiffletree

@MainActor
private func eventually(_ condition: () -> Bool) async throws {
    for _ in 0..<300 where !condition() {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(condition())
}

/// The app across launches: one drafts folder on disk, and hosts that outlive the app.
@MainActor
private final class Phone {
    let root = URL.temporaryDirectory.appending(path: "drafts-\(UUID())", directoryHint: .isDirectory)
    private let lock = Lock()
    private lazy var disk = makeDisk()
    let paired = PairedHost.fake("Studio Mac")
    let mac = MessageHost()
    var limit = DraftStore.photoLimit
    /// Nothing saves by itself unless a test asks for it, so what a relaunch finds was saved at once.
    var delay = Duration.seconds(3600)
    private(set) lazy var store = makeStore()

    deinit { try? FileManager.default.removeItem(at: root) }

    func launch(_ paired: PairedHost? = nil, _ mac: MessageHost? = nil) async throws -> LiveHost {
        let paired = paired ?? self.paired
        let mac = mac ?? self.mac
        let host = LiveHost(id: .paired(paired.id), paired: paired, lastSeen: nil, drafts: store, connect: { mac.connect() })
        try await eventually { host.snapshot != nil }
        return host
    }

    /// iOS ended the app: what was only in memory is gone.
    func relaunch() async throws -> LiveHost {
        store = makeStore()
        return try await launch()
    }

    /// The app left the foreground, then iOS ended it.
    func leaveAndRelaunch() async throws -> LiveHost {
        store.saveAll()
        return try await relaunch()
    }

    private func makeStore() -> DraftStore {
        settle()
        disk = makeDisk()
        return DraftStore(files: disk, photoLimit: limit, delay: delay)
    }

    private func makeDisk() -> DraftFiles {
        DraftFiles(root: root, reader: .init(
            data: { [lock] in
                try lock.check($0)
                return try Data(contentsOf: $0)
            },
            list: { [lock] in
                try lock.check($0)
                return try FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)
            }
        ))
    }

    /// Waits for the writes asked for so far.
    func settle() {
        disk.remove(KeyID(publicKey: DeviceKey().publicKey))
    }

    /// The paths below the drafts folder, as iOS would refuse them.
    var paths: [String] {
        settle()
        return FileManager.default.subpaths(atPath: root.path) ?? []
    }

    /// The files on disk, after the writes asked for so far.
    var files: [String] {
        paths.filter { path in
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: root.appending(path: path).path, isDirectory: &isFolder) && !isFolder.boolValue
        }
    }

    /// Refuses to read what is on disk now, as iOS does before the first unlock.
    func lockFiles(where isLocked: (String) -> Bool = { _ in true }) {
        lock.refused.withLock { [paths = Set(files.filter(isLocked))] in $0 = paths }
    }

    func lockFolder(_ path: String) {
        lock.refused.withLock { $0 = [path] }
    }

    func unlock() {
        lock.refused.withLock { $0 = [] }
    }

    /// What every file on disk holds.
    var contents: [String: Data] {
        Dictionary(uniqueKeysWithValues: files.map { ($0, FileManager.default.contents(atPath: root.appending(path: $0).path) ?? Data()) })
    }
}

/// Which files can't be read.
private final class Lock: Sendable {
    let refused = Mutex<Set<String>>([])

    func check(_ url: URL) throws {
        if refused.withLock({ $0.contains { url.path.hasSuffix($0) } }) { throw CocoaError(.fileReadNoPermission) }
    }
}

/// A photo of noise, large enough for several pieces.
private func photo(side: Int = 700) throws -> Photo {
    var bytes = (0..<side * side * 4).map { _ in UInt8.random(in: 0...255) }
    let context = try #require(CGContext(
        data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ))
    let image = UIImage(cgImage: try #require(context.makeImage()))
    let png = try #require(image.pngData())
    return try #require(Photo(data: png))
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct DraftTests {
    private let phone = Phone()
    private var mac: MessageHost { phone.mac }

    // MARK: - Relaunch

    @Test func aRelaunchRestoresTheDraftAndItsPhotosAndSendsNothing() async throws {
        let first = try await phone.launch().chat(of: "p")
        let photo = try photo()
        first.draft = "The broken screen"
        first.attach(photo)
        first.attach(photo)

        let chat = try await phone.leaveAndRelaunch().chat(of: "p")
        #expect(chat.draft == "The broken screen")
        #expect(chat.photos.map(\.upload.name) == ["Photo 1.jpg", "Photo 2.jpg"])
        #expect(chat.photos.map(\.upload.id) == first.photos.map(\.upload.id))
        #expect(chat.photos.allSatisfy { $0.upload.data == photo.jpeg })
        #expect(!chat.isRestoredUnsent, "a draft was never sent")
        try await eventually { chat.photos.allSatisfy { $0.thumbnail != nil } }
        await chat.reloadAll()
        #expect(mac.requests == 0)

        chat.attach(photo)
        #expect(chat.photos.last?.upload.name == "Photo 3.jpg")
    }

    @Test func typingIsSavedShortlyAfterwards() async throws {
        phone.delay = .milliseconds(20)
        let chat = try await phone.launch().chat(of: "p")
        chat.draft = "Half a thou"
        chat.draft = "Half a thought"
        try await eventually { !phone.files.isEmpty }
        #expect(try await phone.relaunch().chat(of: "p").draft == "Half a thought")
    }

    @Test func anEmptiedComposerLeavesNothingOnDisk() async throws {
        let chat = try await phone.launch().chat(of: "p")
        chat.draft = "Never mind"
        chat.attach(try photo(side: 50))
        phone.store.saveAll()
        #expect(phone.files.count == 2)
        chat.draft = ""
        chat.remove(chat.photos[0].id)
        phone.store.saveAll()
        #expect(phone.files.isEmpty)
    }

    @Test func anUnsentMessageIsOnlyShownUntilItsSendIsTapped() async throws {
        mac.failSend(.lost)
        let first = try await phone.launch().chat(of: "p")
        first.draft = "Ship it"
        await first.send()
        #expect(first.sendFailure != nil)

        mac.fail(nil)
        let before = mac.requests
        let host = try await phone.relaunch()
        let chat = host.chat(of: "p")
        #expect(chat.draft == "Ship it")
        #expect(chat.isRestoredUnsent)
        // Everything a screen does by itself: loading, following events, a new connection.
        let running = Task { await chat.run() }
        try await eventually { chat.hasLoaded }
        host.restart()
        try await eventually { host.snapshot != nil }
        await chat.reloadAll()
        try await Task.sleep(for: .milliseconds(50))
        running.cancel()
        #expect(mac.requests == before, "nothing goes out without a tap")
        #expect(chat.draft == "Ship it")

        await chat.send()
        #expect(mac.posted == ["Ship it"])
        #expect(!chat.isRestoredUnsent)
        #expect(chat.draft.isEmpty)
        try await eventually { phone.files.isEmpty }
    }

    // MARK: - No double send

    @Test func aLostReplyThenARetryAfterARelaunchPostsOnce() async throws {
        mac.failSend(.replyLost)
        let first = try await phone.launch().chat(of: "p")
        first.draft = "Once"
        await first.send()

        mac.fail(nil)
        let chat = try await phone.relaunch().chat(of: "p")
        #expect(chat.isRestoredUnsent)
        await chat.send()
        #expect(mac.sends.count == 2)
        #expect(Set(mac.sends.map(\.id)).count == 1)
        #expect(mac.posted == ["Once"])
        #expect(chat.draft.isEmpty)
        try await eventually { phone.files.isEmpty }
        #expect(try await !phone.relaunch().chat(of: "p").isRestoredUnsent)
    }

    @Test func endingTheAppBeforeTheReplyThenRetryingPostsOnceWithItsPhotos() async throws {
        mac.failSend(.replyHeld)
        let first = try await phone.launch().chat(of: "p")
        first.draft = "Look"
        first.attach(try photo())
        let sending = Task { await first.send() }
        try await eventually { mac.posted == ["Look"] }

        let chat = try await phone.relaunch().chat(of: "p")
        mac.fail(nil)
        let pieces = mac.pieces.count
        #expect(chat.isRestoredUnsent)
        await chat.send()
        #expect(mac.posted == ["Look"])
        #expect(Set(mac.sends.map(\.id)).count == 1)
        #expect(mac.pieces.count == pieces, "resent unchanged, with no upload again")
        #expect(chat.photos.isEmpty)
        mac.resume()
        await sending.value
    }

    @Test func endingTheAppBeforeTheCommandArrivesThenRetryingPostsOnce() async throws {
        mac.failSend(.held)
        let first = try await phone.launch().chat(of: "p")
        first.draft = "Look"
        let sending = Task { await first.send() }
        try await eventually { mac.requests == 1 }

        let chat = try await phone.relaunch().chat(of: "p")
        mac.fail(nil)
        #expect(chat.isRestoredUnsent)
        await chat.send()
        // The first one arrives late after all.
        mac.resume()
        await sending.value
        #expect(mac.sends.count == 2)
        #expect(mac.posted == ["Look"])
    }

    @Test func endingTheAppBetweenSavingAndUploadingKeepsTheSameMessage() async throws {
        mac.fail { $0 is UploadAttachmentCommand ? .held : nil }
        let first = try await phone.launch().chat(of: "p")
        first.draft = "Look"
        first.attach(try photo())
        let sending = Task { await first.send() }
        try await eventually { mac.requests == 1 }

        let host = try await phone.relaunch()
        let key = DraftKey(host: phone.paired.id, projectID: "p")
        let unsent = try #require(phone.store.draft(of: key).unsent)
        #expect(!unsent.mayBeStored)
        #expect(unsent.uploads == first.photos.map(\.upload.id))
        let chat = host.chat(of: "p")
        mac.fail(nil)
        await chat.send()
        #expect(mac.sends.map(\.id) == [unsent.id])
        #expect(mac.posted == ["Look"])
        sending.cancel()
    }

    @Test func endingTheAppMidUploadContinuesIt() async throws {
        mac.fail { ($0 as? UploadAttachmentCommand)?.offset == Upload.pieceLimit ? .refused("The disk is full") : nil }
        let first = try await phone.launch().chat(of: "p")
        first.attach(try photo())
        await first.send()
        #expect(first.sendFailure == "Couldn't upload Photo 1.jpg: The disk is full")
        #expect(mac.pieces.map(\.offset) == [0])

        mac.fail(nil)
        let chat = try await phone.leaveAndRelaunch().chat(of: "p")
        #expect(chat.photos.first?.upload.stored == Upload.pieceLimit)
        await chat.send()
        #expect(mac.pieces.count { $0.offset == 0 } == 1, "it went on where it stopped")
        #expect(mac.posted == [""])
    }

    @Test func anUnfinishedUploadTheHostDroppedStartsAgainUnderNewIDs() async throws {
        mac.fail { ($0 as? UploadAttachmentCommand)?.offset == Upload.pieceLimit ? .refused("The disk is full") : nil }
        let first = try await phone.launch().chat(of: "p")
        first.attach(try photo())
        await first.send()
        let old = first.photos[0].upload.id

        mac.fail(nil)
        mac.dropUploads()
        let chat = try await phone.leaveAndRelaunch().chat(of: "p")
        await chat.send()
        #expect(chat.sendFailure == nil)
        #expect(mac.sends.count == 1)
        #expect(mac.sends[0].uploads != [old])
        #expect(mac.posted.count == 1)
    }

    @Test func aMessageTheHostNeverGotWhoseUploadsAreGoneIsUploadedAgainUnderNewIDs() async throws {
        mac.failSend(.lost)
        let first = try await phone.launch().chat(of: "p")
        first.draft = "Look"
        first.attach(try photo())
        await first.send()
        let old = first.photos[0].upload.id
        let key = DraftKey(host: phone.paired.id, projectID: "p")
        let oldMessage = try #require(phone.store.draft(of: key).unsent?.id)

        mac.fail(nil)
        mac.dropUploads()
        let chat = try await phone.relaunch().chat(of: "p")
        await chat.send()
        #expect(chat.sendFailure == nil)
        #expect(mac.sends.map(\.id).first == oldMessage, "the same message first, in case the host has it")
        #expect(mac.sends.last?.id != oldMessage)
        #expect(mac.sends.last?.uploads != [old])
        #expect(mac.posted == ["Look"])
    }

    /// Its answer was lost: once the connection is back it goes once more by itself.
    @Test func aMessageWhoseAnswerWasLostGoesAgainByItself() async throws {
        mac.failSend(.lost)
        let chat = try await phone.launch().chat(of: "p")
        chat.draft = "Once"
        await chat.send()
        #expect(mac.requests == 1 && mac.sends.isEmpty)
        mac.fail(nil)
        let running = Task { await chat.run() }
        try await eventually { mac.posted == ["Once"] }
        running.cancel()
        #expect(mac.sends.count == 1)
    }

    /// Edited after its answer was lost, or with a photo added, it is the person's to send: nothing goes by itself.
    @Test(arguments: [false, true])
    func aMessageEditedSinceItsAnswerWasLostDoesNotGoByItself(addsPhoto: Bool) async throws {
        mac.failSend(.lost)
        let chat = try await phone.launch().chat(of: "p")
        chat.draft = "Once"
        await chat.send()
        if addsPhoto { chat.attach(try photo()) } else { chat.draft = "Once more" }
        mac.fail(nil)
        let running = Task { await chat.run() }
        try await Task.sleep(for: .milliseconds(300))
        running.cancel()
        #expect(mac.requests == 1)
        #expect(mac.posted.isEmpty)
    }

    /// Lost again, it waits for a tap: only one goes by itself.
    @Test func aMessageGoesAgainByItselfOnlyOnce() async throws {
        mac.failSend(.lost)
        let chat = try await phone.launch().chat(of: "p")
        chat.draft = "Once"
        await chat.send()
        for _ in 0..<2 {
            let running = Task { await chat.run() }
            try await Task.sleep(for: .milliseconds(300))
            running.cancel()
        }
        #expect(mac.requests == 2)
        mac.fail(nil)
        await chat.send()
        #expect(mac.posted == ["Once"])
    }

    @Test func aStoredMessageWhoseUploadsAreGoneIsNotPostedAgain() async throws {
        mac.failSend(.replyLost)
        let first = try await phone.launch().chat(of: "p")
        first.draft = "Look"
        first.attach(try photo())
        await first.send()
        mac.fail(nil)
        mac.dropUploads()
        let chat = try await phone.relaunch().chat(of: "p")
        await chat.send()
        #expect(mac.posted == ["Look"])
        #expect(chat.photos.isEmpty)
    }

    @Test func aMessageThatMayHaveArrivedIsNotPostedAgainToANewCoordinator() async throws {
        mac.failSend(.replyLost)
        let first = try await phone.launch().chat(of: "p")
        first.draft = "Once"
        await first.send()
        mac.fail(nil)
        mac.replaceCoordinator(of: "p")
        let chat = try await phone.relaunch().chat(of: "p")
        #expect(chat.coordinator?.id == "new-p")
        #expect(chat.strandedUnsent?.body == "Once")
        #expect(!chat.canRetry)
        #expect(chat.sendBlock?.contains("coordinator is gone") == true)
        await chat.send()
        // Neither an edit nor an emptied composer makes way for a second one, even over a relaunch.
        chat.draft = "Once, edited"
        await chat.send()
        chat.draft = ""
        let later = try await phone.leaveAndRelaunch().chat(of: "p")
        #expect(later.strandedUnsent?.body == "Once")
        later.draft = "Once"
        await later.send()
        #expect(mac.sends.count == 1)
        #expect(mac.posted == ["Once"])

        later.askToDiscard()
        later.confirmDiscard()
        later.draft = "Another"
        await later.send()
        #expect(mac.posted == ["Once", "Another"])
    }

    @Test func discardingAStrandedMessageLeavesOneEditedSinceInTheComposer() async throws {
        mac.failSend(.replyLost)
        let chat = try await phone.launch().chat(of: "p")
        chat.draft = "Once"
        await chat.send()
        mac.replaceCoordinator(of: "p")
        let later = try await phone.relaunch().chat(of: "p")
        later.draft = "Twice"
        later.askToDiscard()
        later.confirmDiscard()
        #expect(later.draft == "Twice")
        #expect(later.canSend)
    }

    @Test(arguments: [MessageHost.Fault.notSent, .refused("The disk is full")])
    func aMessageThatCertainlyDidNotArriveGoesToTheNewCoordinator(fault: MessageHost.Fault) async throws {
        mac.failSend(fault)
        let first = try await phone.launch().chat(of: "p")
        first.draft = "Once"
        await first.send()
        mac.fail(nil)
        mac.replaceCoordinator(of: "p")
        let chat = try await phone.leaveAndRelaunch().chat(of: "p")
        #expect(chat.strandedUnsent == nil)
        await chat.send()
        #expect(mac.posted == ["Once"])
        #expect(mac.sends.map(\.recipient) == ["new-p"])
    }

    @Test(arguments: [MessageHost.Fault.notSent, .refused("The disk is full")])
    func aRetryThatDidNotArriveSaysNothingOfTheSendBeforeIt(fault: MessageHost.Fault) async throws {
        mac.failSend(.replyLost)
        let first = try await phone.launch().chat(of: "p")
        first.draft = "Once"
        await first.send()
        mac.failSend(fault)
        await first.send()
        mac.fail(nil)
        mac.replaceCoordinator(of: "p")
        let chat = try await phone.leaveAndRelaunch().chat(of: "p")
        #expect(chat.strandedUnsent?.body == "Once")
        await chat.send()
        #expect(mac.posted == ["Once"])
    }

    // MARK: - When sending is impossible

    @Test func nothingIsSentWithoutASnapshotAConnectionOrControl() async throws {
        mac.failSend(.notSent)
        let first = try await phone.launch().chat(of: "p")
        first.draft = "A"
        await first.send()
        mac.fail(nil)
        let before = mac.requests

        let connection = FakeConnection()
        _ = try await phone.leaveAndRelaunch()
        let host = LiveHost(id: .paired(phone.paired.id), paired: phone.paired, lastSeen: nil, drafts: phone.store, connect: { connection })
        let chat = host.chat(of: "p")
        let address = HostAddress(host: "studio.local")
        #expect(chat.isRestoredUnsent)
        #expect(!chat.canRetry && !chat.canSend)
        #expect(chat.sendBlock == "Not connected to Studio Mac.")
        await chat.send()
        #expect(chat.sendFailure == nil && chat.isRestoredUnsent, "a tap that can't send changes nothing")

        // Connected, and the snapshot not here yet.
        connection.set(try JSONDecoder().decode(Snapshot.self, from: Data(#"{"projects": [], "sessions": [], "attention": []}"#.utf8)))
        connection.yield(.connected(address: address, level: .control))
        try await eventually { host.isConnected }
        #expect(!chat.canRetry && !chat.canSend)
        #expect(chat.sendBlock?.hasPrefix("Waiting for Studio Mac") == true)

        connection.set(.with(open: 0))
        connection.yield(.connected(address: address, level: .viewOnly))
        try await eventually { chat.coordinator != nil && host.level == .viewOnly }
        #expect(!chat.canRetry && !chat.canSend)
        #expect(chat.sendBlock == AccessLevel.viewOnly.explanation)
        await chat.send()
        #expect(chat.isRestoredUnsent)

        connection.yield(.connected(address: address, level: .control))
        try await eventually { host.level == .control }
        #expect(chat.canRetry && chat.canSend)
        #expect(chat.sendBlock == nil)
        connection.yield(.waiting(attempt: 1, error: .closed))
        try await eventually { !host.isConnected }
        #expect(!chat.canRetry && !chat.canSend)
        #expect(mac.requests == before)
    }

    @Test func anUnsentAnswerIsNotSentWithoutAConnectionOrControl() async throws {
        mac.fail { _ in .lost }
        let first = InboxModel(host: try await phone.launch())
        await first.answer(try item("a", in: first), with: "Red")
        _ = try await phone.relaunch()
        let connection = FakeConnection(snapshot: .with(open: 1))
        let host = LiveHost(id: .paired(phone.paired.id), paired: phone.paired, lastSeen: nil, connect: { connection })
        let address = HostAddress(host: "studio.local")
        connection.yield(.connected(address: address, level: .control))
        try await eventually { host.snapshot != nil }
        let model = InboxModel(host: host)
        let question = try item("a0", in: model)
        await model.answer(question, with: "Red")
        #expect(model.unsentBlock == nil)
        #expect(model.errors["a0"] == "Not faked")

        connection.failure = .closed
        connection.yield(.waiting(attempt: 1, error: .closed))
        try await eventually { !host.isConnected }
        #expect(model.unsentBlock == "Reconnecting to Studio Mac…")
        #expect(model.unsentAnswer(to: question) == "Red", "still shown")
        await model.sendUnsent(question)
        #expect(model.errors["a0"] == "Not faked", "nothing was tried")
        connection.yield(.connected(address: address, level: .viewOnly))
        try await eventually { host.level == .viewOnly }
        #expect(model.unsentBlock == AccessLevel.viewOnly.explanation)
        await model.sendUnsent(question)
        #expect(model.errors["a0"] == "Not faked")
    }

    // MARK: - Files that can't be read

    /// A draft with a photo, then a relaunch before the first unlock.
    private func relaunchLocked(text: String = "Older", where isLocked: (String) -> Bool = { _ in true }) async throws -> LiveHost {
        let first = try await phone.launch()
        first.chat(of: "p").draft = text
        first.chat(of: "p").attach(try photo(side: 50))
        phone.store.saveAll()
        phone.lockFiles(where: isLocked)
        return try await phone.relaunch()
    }

    @Test(arguments: [".json", ".jpg", ""])
    func whatIsTypedWhileADraftCantBeReadIsMergedWithItOnceItCan(locked: String) async throws {
        let host = try await relaunchLocked { $0.hasSuffix(locked) }
        let older = phone.contents
        let chat = host.chat(of: "p")
        #expect(chat.hasUnreadDraft)
        #expect(chat.draft.isEmpty)
        chat.draft = "Newer"
        chat.attach(try photo(side: 50))
        #expect(chat.sendBlock?.contains("can't be read") == true)
        await chat.send()
        #expect(mac.requests == 0)
        phone.store.saveAll()
        let files = phone.contents
        #expect(older.allSatisfy { files[$0.key] == $0.value }, "what can't be read is left as it is")
        #expect(files.count == 4, "and what was typed is kept beside it")

        phone.store.readAgain()
        #expect(chat.draft == "Newer", "still locked")
        phone.unlock()
        phone.store.readAgain()
        #expect(!chat.hasUnreadDraft)
        #expect(chat.draft == "Older\n\nNewer")
        #expect(chat.photos.map(\.upload.name) == ["Photo 1.jpg", "Photo 2.jpg"])
        phone.store.saveAll()
        #expect(phone.files.count == 3, "one draft again, with both photos")
        let later = try await phone.relaunch().chat(of: "p")
        #expect(later.draft == "Older\n\nNewer")
        #expect(later.photos.count == 2)
        #expect(later.losses.isEmpty)
        #expect(chat.canSend)
    }

    @Test func draftsThatStayUnreadableThroughARelaunchLoseNothing() async throws {
        _ = try await relaunchLocked()
        let older = phone.contents
        try await phone.relaunch().chat(of: "p").draft = "Second"
        // The second can't be read either next time.
        phone.store.saveAll()
        phone.lockFiles()
        let third = try await phone.relaunch().chat(of: "p")
        #expect(third.draft.isEmpty)
        third.draft = "Third"
        phone.store.saveAll()
        phone.store.readAgain()
        // Nor the third, over one more relaunch.
        phone.lockFiles()
        let fourth = try await phone.relaunch().chat(of: "p")
        let files = phone.contents
        #expect(older.allSatisfy { files[$0.key] == $0.value })
        #expect(files.count == 4)

        phone.unlock()
        phone.store.readAgain()
        for text in ["Older", "Second", "Third"] { #expect(fourth.draft.contains(text)) }
        #expect(fourth.photos.count == 1)
        phone.store.saveAll()
        #expect(phone.files.count == 2)
        #expect(try await phone.relaunch().chat(of: "p").draft == fourth.draft)
    }

    @Test func whatWasTypedBesideAnUnreadableDraftIsThereAfterARelaunch() async throws {
        let chat = try await relaunchLocked().chat(of: "p")
        chat.draft = "Newer"
        let later = try await phone.leaveAndRelaunch().chat(of: "p")
        #expect(later.draft == "Newer")
        #expect(later.hasUnreadDraft)
        later.draft = ""
        phone.store.saveAll()
        #expect(phone.files.count == 2, "clearing it leaves what can't be read")
        phone.unlock()
        #expect(try await phone.relaunch().chat(of: "p").draft == "Older")
    }

    @Test func aFolderThatCantBeListedIsNotEmpty() async throws {
        let first = try await phone.launch()
        first.chat(of: "p").draft = "Older"
        phone.store.saveAll()
        let older = phone.contents
        phone.lockFolder(phone.paired.id.hex)
        let chat = try await phone.relaunch().chat(of: "p")
        #expect(chat.hasUnreadDraft)
        chat.draft = "Newer"
        phone.store.saveAll()
        let files = phone.contents
        #expect(older.allSatisfy { files[$0.key] == $0.value })
        phone.unlock()
        phone.store.readAgain()
        #expect(chat.draft == "Older\n\nNewer")
        phone.store.saveAll()
        #expect(phone.files.count == 1)
    }

    @Test func anUnsentMessageThatCouldNotBeReadIsKeptApartFromWhatIsTyped() async throws {
        mac.failSend(.replyLost)
        let first = try await phone.launch().chat(of: "p")
        first.draft = "Sent"
        await first.send()
        mac.fail(nil)
        phone.lockFiles()
        let chat = try await phone.relaunch().chat(of: "p")
        chat.draft = "Next"
        await chat.send()
        #expect(mac.sends.count == 1)
        phone.unlock()
        phone.store.readAgain()
        #expect(chat.separateUnsent?.body == "Sent")
        #expect(chat.draft == "Next")
        #expect(chat.isRestoredUnsent)
        await chat.send()
        await chat.send()
        #expect(mac.posted == ["Sent", "Next"])
    }

    @Test func theAppReadsAgainWhenUnlockedAndWhenItComesToTheForeground() async throws {
        for isUnlock in [true, false] {
            let phone = Phone()
            let first = try await phone.launch()
            first.chat(of: "p").draft = "Older"
            phone.store.saveAll()
            phone.lockFiles()
            let chat = try await phone.relaunch().chat(of: "p")
            let app = AppModel(.init(
                store: InMemoryPairedHostStore([]), preferences: Preferences(UserDefaults(suiteName: "tests.\(UUID())")!),
                connect: { _ in FakeConnection() }, demo: { DemoHostConnection() }, pair: { _ in phone.paired },
                deviceName: "Test iPhone", drafts: phone.store
            ))
            phone.unlock()
            if isUnlock { app.protectedDataBecameAvailable() } else { app.returnedToForeground() }
            #expect(chat.draft == "Older")
        }
    }

    @Test func anAnswerThatCouldNotBeReadIsMergedWithWhatIsTyped() async throws {
        let first = InboxModel(host: try await phone.launch())
        first.setOwnWords("Older", for: try item("a", in: first))
        phone.store.saveAll()
        let older = phone.contents
        phone.lockFiles()
        let model = InboxModel(host: try await phone.relaunch())
        #expect(model.ownWords(for: try item("a", in: model)).isEmpty)
        model.setOwnWords("Newer", for: try item("a", in: model))
        phone.store.saveAll()
        let files = phone.contents
        #expect(older.allSatisfy { files[$0.key] == $0.value })
        #expect(files.count == 2)
        phone.unlock()
        phone.store.readAgain()
        #expect(model.ownWords(for: try item("a", in: model)) == "Older\n\nNewer")
        phone.store.saveAll()
        #expect(phone.files.count == 1)
    }

    @Test func aPhotoWhoseFileIsGoneIsSaidToBeUnreadable() async throws {
        mac.failSend(.replyLost)
        let first = try await phone.launch().chat(of: "p")
        first.draft = "Look"
        first.attach(try photo(side: 50))
        first.attach(try photo(side: 50))
        await first.send()
        let file = try #require(phone.files.first { $0.hasSuffix(".jpg") })
        try FileManager.default.removeItem(at: phone.root.appending(path: file))
        mac.fail(nil)

        let chat = try await phone.relaunch().chat(of: "p")
        #expect(chat.losses.count == 1)
        #expect(chat.losses.first?.hasPrefix("Couldn't read Photo ") == true)
        #expect(chat.removedPhotos.isEmpty)
        await chat.send()
        #expect(mac.posted == ["Look"], "the message goes again unchanged")
        #expect(Set(mac.sends.map(\.id)).count == 1)
        let later = try await phone.leaveAndRelaunch().chat(of: "p")
        #expect(later.losses.count == 1, "still told after a relaunch")
        later.dismissLosses()
        #expect(try await phone.leaveAndRelaunch().chat(of: "p").losses.isEmpty)
    }

    @Test func aFileThisVersionDoesNotUnderstandIsKeptAsideWithinTheLimit() async throws {
        let photo = try photo(side: 200)
        phone.limit = photo.jpeg.count * 2 + 100
        let first = try await phone.launch().chat(of: "p")
        first.draft = "Older"
        first.attach(photo)
        phone.store.saveAll()
        let json = try #require(phone.files.first { $0.hasSuffix("draft.json") })
        try Data("{}".utf8).write(to: phone.root.appending(path: json))
        let host = try await phone.relaunch()
        #expect(host.chat(of: "p").draft.isEmpty)
        #expect(phone.files.allSatisfy { $0.contains("/aside/") })
        #expect(phone.contents.values.contains(photo.jpeg), "kept, not deleted")

        // A newer photo makes it too much.
        host.chat(of: "q").attach(photo)
        #expect(phone.files.contains { $0.contains("/aside/") && $0.hasSuffix(".jpg") } )
        host.chat(of: "q").attach(photo)
        #expect(!phone.files.contains { $0.contains("/aside/") && $0.hasSuffix(".jpg") })
        #expect(host.chat(of: "q").photos.count == 2, "before any photo still in a composer")
        let later = try await phone.leaveAndRelaunch().chat(of: "p")
        #expect(later.losses == ["Removed to make room: an earlier draft this version couldn't read"])
        later.dismissLosses()
        #expect(try await phone.relaunch().chat(of: "p").losses.isEmpty)
    }

    @Test func anEditedMessageAfterALostReplyIsANewMessageWithNewUploads() async throws {
        mac.failSend(.replyLost)
        let first = try await phone.launch().chat(of: "p")
        first.draft = "One"
        first.attach(try photo(side: 50))
        await first.send()
        mac.fail(nil)
        let chat = try await phone.relaunch().chat(of: "p")
        chat.draft = "Two"
        await chat.send()
        #expect(chat.sendFailure == nil)
        #expect(mac.posted == ["One", "Two"])
        #expect(Set(mac.sends.map(\.id)).count == 2)
        #expect(Set(mac.sends.flatMap(\.uploads)).count == 2)
    }

    @Test func theConversationShowingTheMessageClearsItsSavedCopy() async throws {
        mac.failSend(.replyLost)
        let first = try await phone.launch().chat(of: "p")
        first.draft = "Once"
        await first.send()
        let chat = try await phone.relaunch().chat(of: "p")
        await chat.reloadAll()
        #expect(chat.draft.isEmpty)
        #expect(!chat.isRestoredUnsent)
        #expect(!chat.canSend)
        try await eventually { phone.files.isEmpty }
        #expect(mac.sends.count == 1)
    }

    @Test func aMessageThatCannotBeSavedIsNotSent() async throws {
        // A file where the folder goes makes every write fail.
        let chat = try await phone.launch().chat(of: "p")
        try Data().write(to: URL(filePath: phone.root.path))
        chat.draft = "Ship it"
        await chat.send()
        #expect(mac.requests == 0)
        #expect(chat.sendFailure?.contains("wasn't sent") == true)
        #expect(chat.draft == "Ship it")
    }

    // MARK: - Typing during a send

    @Test func textTypedDuringASendSurvives() async throws {
        mac.failSend(.replyHeld)
        let chat = try await phone.launch().chat(of: "p")
        chat.draft = "First"
        let sending = Task { await chat.send() }
        try await eventually { mac.posted == ["First"] }
        chat.draft = "First, and then"
        mac.resume()
        await sending.value
        #expect(chat.draft == ", and then", "what was sent is gone, so it is not sent again")
        #expect(chat.sendFailure == nil)

        let restored = try await phone.leaveAndRelaunch().chat(of: "p")
        #expect(restored.draft == ", and then")
        #expect(!restored.isRestoredUnsent)
    }

    // MARK: - Ask

    private let question = "Is tidepool #221 ready for me to merge?"

    @Test func anAddedQuestionIsSavedLikeAnyDraftAndNotSent() async throws {
        let first = try await phone.launch().chat(of: "p")
        first.draft = "Typed"
        first.addToDraft(question)
        let chat = try await phone.leaveAndRelaunch().chat(of: "p")
        #expect(chat.draft == "Typed\n\n\(question)")
        #expect(!chat.isRestoredUnsent)
        chat.addToDraft(question)
        #expect(chat.draft == "Typed\n\n\(question)", "asked once")
        #expect(mac.requests == 0)
    }

    @Test func aQuestionAddedDuringASendIsAllThatIsLeftOfTheDraft() async throws {
        mac.failSend(.replyHeld)
        let chat = try await phone.launch().chat(of: "p")
        chat.draft = "  Sent "
        let sending = Task { await chat.send() }
        try await eventually { mac.posted == ["Sent"] }
        chat.addToDraft(question)
        mac.resume()
        await sending.value
        mac.fail(nil)
        #expect(chat.draft == question)
        #expect(try await phone.leaveAndRelaunch().chat(of: "p").draft == question)
        await chat.send()
        #expect(mac.posted == ["Sent", question])
    }

    @Test(arguments: [false, true], [MessageHost.Fault.heldThenLost, .replyHeldThenLost])
    func aQuestionAddedDuringASendThatFailsGoesByItself(relaunches: Bool, fault: MessageHost.Fault) async throws {
        mac.failSend(fault)
        let first = try await phone.launch().chat(of: "p")
        first.draft = "Sent"
        let sending = Task { await first.send() }
        try await eventually { mac.requests == 1 }
        first.addToDraft(question)
        var chat = first
        if relaunches { chat = try await phone.leaveAndRelaunch().chat(of: "p") }
        mac.resume()
        await sending.value
        mac.fail(nil)
        #expect(chat.separateUnsent?.body == "Sent")
        #expect(chat.draft == question)
        await chat.send()
        await chat.send()
        #expect(mac.posted == ["Sent", question], "each once, and neither within the other")
    }

    struct Sent: Sendable {
        let text: String
        let photos: Int
    }

    /// What happens before the question is added.
    enum Meanwhile: CaseIterable {
        case nothing, relaunch
    }

    private nonisolated static let sentMessages: [Sent] = [Sent(text: "Sent", photos: 0), Sent(text: "", photos: 2), Sent(text: "Sent", photos: 1)]

    /// Sends the message, losing the reply, and adds the question beside it.
    private func askBeside(_ sent: Sent, after meanwhile: Meanwhile, fault: MessageHost.Fault = .replyLost) async throws -> ProjectChat {
        mac.failSend(fault)
        var chat = try await phone.launch().chat(of: "p")
        chat.draft = sent.text
        for _ in 0..<sent.photos { chat.attach(try photo(side: 50)) }
        await chat.send()
        mac.fail(nil)
        if meanwhile == .relaunch { chat = try await phone.leaveAndRelaunch().chat(of: "p") }
        chat.addToDraft(question)
        return chat
    }

    @Test(arguments: sentMessages, Meanwhile.allCases)
    func aQuestionAddedBesideAMessageThatMayHaveArrivedGoesByItself(sent: Sent, meanwhile: Meanwhile) async throws {
        var chat = try await askBeside(sent, after: meanwhile)
        #expect(chat.separateUnsent?.body == sent.text)
        #expect(chat.separateUnsent?.uploads.count == sent.photos)
        #expect(chat.draft == question)
        #expect(chat.composerPhotos.isEmpty)
        #expect(mac.sends.count == 1)
        chat = try await phone.leaveAndRelaunch().chat(of: "p")
        #expect(chat.draft == question)
        await chat.send()
        #expect(chat.draft == question && chat.photos.isEmpty)
        await chat.send()
        #expect(mac.posted == [sent.text, question])
        #expect(mac.sends.last?.uploads == [])
        #expect(Set(mac.sends.flatMap(\.uploads)).count == sent.photos, "each photo once")
    }

    /// Opening the chat, as Ask does, loads the page that shows the message.
    @Test(arguments: sentMessages, Meanwhile.allCases)
    func aQuestionBesideAMessageThatTurnsOutStoredIsAllThatIsLeft(sent: Sent, meanwhile: Meanwhile) async throws {
        let chat = try await askBeside(sent, after: meanwhile)
        await chat.reloadAll()
        #expect(chat.separateUnsent == nil)
        #expect(chat.draft == question)
        #expect(chat.photos.isEmpty)
        await chat.send()
        #expect(mac.posted == [sent.text, question])
        #expect(mac.sends.last?.uploads == [])
        #expect(Set(mac.sends.flatMap(\.uploads)).count == sent.photos)
    }

    @Test func aQuestionAddedToPhotosThatCertainlyDidNotArriveGoesWithThem() async throws {
        let chat = try await askBeside(Sent(text: "", photos: 1), after: .nothing, fault: .notSent)
        #expect(chat.separateUnsent == nil)
        #expect(chat.draft == question && chat.composerPhotos.count == 1)
        await chat.send()
        #expect(mac.posted == [question])
        #expect(mac.sends.last?.uploads.count == 1)
    }

    @Test func aQuestionAddedToPhotosNeverSentGoesWithThem() async throws {
        let chat = try await phone.launch().chat(of: "p")
        chat.attach(try photo(side: 50))
        chat.addToDraft(question)
        #expect(chat.separateUnsent == nil)
        await chat.send()
        #expect(mac.posted == [question])
        #expect(mac.sends.last?.uploads.count == 1)
    }

    @Test func aQuestionAddedAfterASendThatCertainlyDidNotArriveJoinsIt() async throws {
        mac.failSend(.notSent)
        let chat = try await phone.launch().chat(of: "p")
        chat.draft = "Typed"
        await chat.send()
        mac.fail(nil)
        chat.addToDraft(question)
        #expect(chat.draft == "Typed\n\n\(question)")
        await chat.send()
        #expect(mac.posted == ["Typed\n\n\(question)"])
    }

    @Test func aMessageEditedSinceItsReplyWasLostStaysWholeWhenItTurnsOutStored() async throws {
        mac.failSend(.replyLost)
        let chat = try await phone.launch().chat(of: "p")
        chat.draft = "Ship it"
        await chat.send()
        mac.fail(nil)
        chat.draft = "Ship it tomorrow"
        await chat.reloadAll()
        #expect(chat.draft == "Ship it tomorrow")
    }

    enum Edit: CaseIterable {
        case text, photoAdded, firstPhotoRemoved, lastPhotoRemoved, textRemoved
    }

    @Test(arguments: Edit.allCases, [false, true])
    func anEditedMessageKeepsItsPhotosWhenTheSentOneTurnsOutStored(edit: Edit, relaunches: Bool) async throws {
        mac.failSend(.replyLost)
        var chat = try await phone.launch().chat(of: "p")
        let attached: [Photo] = try (0..<3).map { _ in try photo(side: 50) }
        chat.draft = "Look"
        chat.attach(attached[0])
        chat.attach(attached[1])
        await chat.send()
        mac.fail(nil)
        let ids = chat.photos.map(\.id)
        switch edit {
        case .text: chat.draft = "Look at the left one"
        case .photoAdded: chat.attach(attached[2])
        case .firstPhotoRemoved: chat.remove(ids[0])
        case .lastPhotoRemoved: chat.remove(ids[1])
        case .textRemoved: chat.draft = ""
        }
        let (text, photos) = (chat.draft, chat.photos.map(\.upload.data))
        if relaunches {
            chat = try await phone.leaveAndRelaunch().chat(of: "p")
            try await eventually { chat.photos.allSatisfy { $0.thumbnail != nil } }
        }
        await chat.reloadAll()
        #expect(mac.posted == ["Look"])
        #expect(chat.draft == text)
        #expect(chat.photos.map(\.upload.data) == photos)
        #expect(chat.separateUnsent == nil && !chat.isRestoredUnsent && chat.sendFailure == nil)
        let shown = try #require(chat.messages.last?.attachments.map { chat.thumbnails[$0.path] != nil })
        #expect(shown == [edit != .firstPhotoRemoved, edit != .lastPhotoRemoved], "each photo under its own attachment")

        // It is still there after another relaunch, and goes as a message of its own.
        let later = try await phone.leaveAndRelaunch().chat(of: "p")
        #expect(later.draft == text)
        #expect(later.photos.map(\.upload.data) == photos)
        #expect(later.losses.isEmpty)
        await later.send()
        #expect(later.sendFailure == nil)
        #expect(mac.posted == ["Look", text])
        #expect(mac.sends.last?.uploads.count == photos.count)
        #expect(Set(mac.sends.flatMap(\.uploads)).count == 2 + photos.count, "under uploads of their own")
        #expect(mac.sends.count == 2)
    }

    @Test func anUneditedMessageGoesWithItsPhotosWhenItTurnsOutStored() async throws {
        mac.failSend(.replyLost)
        let chat = try await phone.launch().chat(of: "p")
        chat.draft = "Look"
        chat.attach(try photo(side: 50))
        await chat.send()
        mac.fail(nil)
        await chat.reloadAll()
        #expect(chat.draft.isEmpty && chat.photos.isEmpty)
        try await eventually { phone.files.isEmpty }
    }

    @Test func aNextMessageThatBeginsLikeTheOneSentStaysWhole() async throws {
        let chat = try await sendPhotoThenType()
        chat.draft = ""
        chat.draft = "next"
        await chat.send()
        #expect(chat.draft == "next")

        mac.failSend(.replyLost)
        await chat.send()
        mac.fail(nil)
        chat.addToDraft("next, please")
        #expect(chat.separateUnsent?.body == "next")
        await chat.send()
        #expect(chat.draft == "next, please")
        #expect(mac.posted == ["", "next"])
    }

    /// Dictation repeats what the composer held when it began, unless it is told of the change.
    @Test func everyChangeToTheDraftOtherThanTypingIsToldToDictation() async throws {
        let chat = try await phone.launch().chat(of: "p")
        chat.draft = "Typed"
        #expect(chat.rewrites == 0)
        chat.addToDraft(question)
        #expect(chat.rewrites == 1)
        await chat.send()
        #expect(chat.draft.isEmpty)
        #expect(chat.rewrites == 2)
        phone.store.saveAll()
        chat.draft = "Sent"
        mac.failSend(.replyLost)
        await chat.send()
        #expect(chat.rewrites == 2, "the composer keeps it")
        await chat.reloadAll()
        #expect(chat.draft.isEmpty)
        #expect(chat.rewrites == 3)
    }

    // MARK: - Pairing again

    /// An app with two paired Macs, over the phone's drafts.
    private func app(_ office: PairedHost, _ officeMac: MessageHost) -> AppModel {
        let store = InMemoryPairedHostStore([phone.paired, office])
        return AppModel(.init(
            store: store, preferences: Preferences(UserDefaults(suiteName: "tests.\(UUID())")!),
            connect: { [mac, phone] in $0.id == phone.paired.id ? mac.connect() : officeMac.connect() },
            demo: { DemoHostConnection() }, pair: { [phone] _ in phone.paired }, deviceName: "Test iPhone", drafts: phone.store
        ))
    }

    private func pairAgain(_ app: AppModel) async throws {
        let code = #"{"host_key":"\#(phone.paired.publicKey.base64EncodedString())","host_name":"Studio Mac","addresses":["192.168.1.20"],"port":47821,"secret":"\#(Data(count: 16).base64EncodedString())"}"#
        _ = try await app.pair(try QRPayload(scanned: code))
        try await eventually { app.host(.paired(phone.paired.id))?.snapshot != nil }
    }

    @Test func draftsAndAnswersFollowTheHostPairedAgainAndNoOther() async throws {
        let office = PairedHost.fake("Office mini")
        let app = app(office, MessageHost())
        let old = try #require(app.host(.paired(phone.paired.id)))
        let other = try #require(app.host(.paired(office.id)))
        try await eventually { old.snapshot != nil && other.snapshot != nil }
        let oldChat = old.chat(of: "p")
        let oldInbox = InboxModel(host: old)
        let question = try item("a", in: oldInbox)
        oldChat.draft = "Draft"
        oldChat.attach(try photo(side: 50))
        oldInbox.setOwnWords("Words", for: question)

        try await pairAgain(app)
        let new = try #require(app.host(.paired(phone.paired.id)))
        #expect(new !== old)
        #expect(new.chat(of: "p").draft == "Draft")
        #expect(new.chat(of: "p").photos.count == 1)
        let inbox = InboxModel(host: new)
        #expect(inbox.ownWords(for: try item("a", in: inbox)) == "Words")
        // The old host's screens may still be there for a moment.
        oldChat.draft = "Too late"
        oldInbox.setOwnWords("Too late", for: question)
        #expect(new.chat(of: "p").draft == "Draft")
        #expect(inbox.ownWords(for: try item("a", in: inbox)) == "Words")
        #expect(other.chat(of: "p").draft.isEmpty)
        let otherInbox = InboxModel(host: other)
        #expect(otherInbox.ownWords(for: try item("a", in: otherInbox)).isEmpty)

        let later = try await phone.leaveAndRelaunch()
        #expect(later.chat(of: "p").draft == "Draft")
        #expect(mac.requests == 0)
    }

    @Test func aMessageOnItsWayWhilePairingAgainIsNotSentTwice() async throws {
        let app = app(PairedHost.fake("Office mini"), MessageHost())
        let old = try #require(app.host(.paired(phone.paired.id)))
        try await eventually { old.snapshot != nil }
        mac.failSend(.replyHeld)
        let oldChat = old.chat(of: "p")
        oldChat.draft = "Once"
        let sending = Task { await oldChat.send() }
        try await eventually { mac.posted == ["Once"] }
        try await pairAgain(app)
        let chat = try #require(app.host(.paired(phone.paired.id))).chat(of: "p")
        mac.fail(nil)
        #expect(chat.isRestoredUnsent)
        mac.resume()
        await sending.value
        #expect(mac.sends.count == 1, "nothing goes by itself")
        await chat.send()
        #expect(mac.posted == ["Once"])
        #expect(chat.draft.isEmpty)
    }

    @Test func textClearedDuringASendThatFailsComesBack() async throws {
        mac.failSend(.heldThenLost)
        let chat = try await phone.launch().chat(of: "p")
        chat.draft = "First"
        let sending = Task { await chat.send() }
        try await eventually { mac.requests == 1 }
        chat.draft = ""
        let relaunched = try await phone.leaveAndRelaunch().chat(of: "p")
        #expect(relaunched.draft == "First")
        #expect(relaunched.isRestoredUnsent)
        mac.resume()
        await sending.value
        #expect(chat.sendFailure != nil)
        #expect(chat.draft == "First")
        #expect(mac.posted.isEmpty)
    }

    @Test func aPhotoAttachedDuringASendSurvivesIt() async throws {
        mac.failSend(.replyHeld)
        let chat = try await phone.launch().chat(of: "p")
        chat.attach(try photo(side: 50))
        let sending = Task { await chat.send() }
        try await eventually { mac.posted == [""] }
        chat.attach(try photo(side: 50))
        mac.resume()
        await sending.value
        #expect(chat.photos.map(\.upload.name) == ["Photo 2.jpg"])
        #expect(try await phone.leaveAndRelaunch().chat(of: "p").photos.map(\.upload.name) == ["Photo 2.jpg"])
    }

    /// Sends a photo, types "next" while it is on its way, and loses the reply.
    private func sendPhotoThenType() async throws -> ProjectChat {
        mac.failSend(.replyHeldThenLost)
        let chat = try await phone.launch().chat(of: "p")
        chat.attach(try photo(side: 50))
        let sending = Task { await chat.send() }
        try await eventually { mac.posted == [""] }
        chat.draft = "next"
        mac.resume()
        await sending.value
        mac.fail(nil)
        return chat
    }

    @Test func aRetryAfterTypingDuringASendPostsTheSameMessageOnceAndKeepsTheText() async throws {
        let chat = try await sendPhotoThenType()
        #expect(chat.separateUnsent != nil)
        #expect(chat.composerPhotos.isEmpty)
        #expect(!chat.canSend, "the next message waits its turn")
        await chat.send()
        #expect(mac.posted == [""])
        #expect(Set(mac.sends.map(\.id)).count == 1)
        #expect(chat.draft == "next")
        #expect(chat.photos.isEmpty)
        await chat.send()
        #expect(mac.posted == ["", "next"])
        #expect(mac.sends.last?.uploads == [])
    }

    @Test func typingDuringASendThenEndingTheAppShowsBothAndPostsTheFirstOnce() async throws {
        mac.failSend(.replyHeld)
        let first = try await phone.launch().chat(of: "p")
        first.attach(try photo(side: 50))
        let sending = Task { await first.send() }
        try await eventually { mac.posted == [""] }
        first.draft = "next"
        let chat = try await phone.leaveAndRelaunch().chat(of: "p")
        mac.fail(nil)
        #expect(chat.isRestoredUnsent)
        #expect(chat.separateUnsent?.uploads.count == 1)
        #expect(chat.draft == "next")
        await chat.send()
        #expect(mac.posted == [""])
        #expect(chat.draft == "next")
        mac.resume()
        await sending.value
    }

    @Test(arguments: [false, true])
    func wordsReplacedDuringASendThatFailsAreNotLost(relaunches: Bool) async throws {
        mac.failSend(.heldThenLost)
        let first = try await phone.launch().chat(of: "p")
        first.draft = "A"
        let sending = Task { await first.send() }
        try await eventually { mac.requests == 1 }
        first.draft = "B"
        var chat = first
        if relaunches { chat = try await phone.leaveAndRelaunch().chat(of: "p") }
        mac.resume()
        await sending.value
        mac.fail(nil)
        #expect(chat.separateUnsent?.body == "A")
        // Emptying the composer does not drop it.
        chat.draft = ""
        #expect(chat.separateUnsent?.body == "A")
        chat.draft = "B"
        await chat.send()
        await chat.send()
        #expect(mac.posted == ["A", "B"])
        #expect(chat.draft.isEmpty)
    }

    @Test func discardingTheUnsentMessageLeavesTheNextOneToSend() async throws {
        let chat = try await sendPhotoThenType()
        chat.confirmDiscard()
        #expect(chat.separateUnsent != nil, "only after it was asked")
        chat.askToDiscard()
        #expect(chat.discarding?.discardQuestion == "Discard 1 photo?")
        #expect(chat.separateUnsent != nil, "asking discards nothing")
        chat.keepUnsent()
        chat.confirmDiscard()
        #expect(chat.separateUnsent != nil && chat.photos.count == 1)
        chat.askToDiscard()
        chat.confirmDiscard()
        #expect(chat.discarding == nil)
        #expect(chat.photos.isEmpty)
        #expect(chat.canSend)
        let restored = try await phone.leaveAndRelaunch().chat(of: "p")
        #expect(restored.draft == "next")
        #expect(!restored.isRestoredUnsent)
        #expect(phone.files.count == 1)
        #expect(mac.sends.count == 1)
    }

    @Test func discardNamesTheFirstWordsAndThePhotos() {
        let long = UnsentMessage(recipient: "s", body: "one two three\nfour five six seven", uploads: ["a", "b"])
        #expect(long.discardQuestion == "Discard “one two three four five six…” and 2 photos?")
        #expect(UnsentMessage(recipient: "s", body: "one two", uploads: []).discardQuestion == "Discard “one two”?")
        #expect(UnsentMessage(recipient: "s", body: String(repeating: "x", count: 99), uploads: []).discardQuestion.count < 80)
    }

    @Test func anEditAfterTheFailureIsStillANewMessage() async throws {
        mac.failSend(.lost)
        let chat = try await phone.launch().chat(of: "p")
        chat.draft = "A"
        await chat.send()
        mac.fail(nil)
        chat.draft = "A, edited"
        #expect(chat.separateUnsent == nil)
        await chat.send()
        #expect(mac.posted == ["A, edited"])
    }

    // MARK: - Thumbnails

    @Test func aMessageSettledBeforeItsPhotosDecodeKeepsNoBlankThumbnail() async throws {
        mac.failSend(.replyLost)
        let first = try await phone.launch().chat(of: "p")
        let photo = try photo()
        for _ in 0..<10 { first.attach(photo) }
        await first.send()
        // The newest page comes before ten photos, decoded one after another, are ready.
        let chat = try await phone.relaunch().chat(of: "p")
        #expect(chat.photos.allSatisfy { $0.thumbnail == nil })
        await chat.reloadAll()
        #expect(chat.photos.isEmpty)
        let attachments = try #require(chat.messages.last?.attachments)
        #expect(attachments.count == 10)
        #expect(chat.thumbnails.count < 10, "those not decoded are left to be fetched")
        #expect(chat.thumbnails.values.allSatisfy { $0.size.width > 0 })
    }

    // MARK: - Hosts and projects

    @Test func twoHostsAndTwoProjectsDoNotMix() async throws {
        let office = PairedHost.fake("Office mini")
        let officeMac = MessageHost()
        let first = try await phone.launch()
        first.chat(of: "p").draft = "Studio p"
        first.chat(of: "q").draft = "Studio q"
        try await phone.launch(office, officeMac).chat(of: "p").draft = "Office p"

        let studio = try await phone.leaveAndRelaunch()
        let other = try await phone.launch(office, officeMac)
        #expect(studio.chat(of: "p").draft == "Studio p")
        #expect(studio.chat(of: "q").draft == "Studio q")
        #expect(other.chat(of: "p").draft == "Office p")
        #expect(other.chat(of: "q").draft.isEmpty)

        await studio.chat(of: "p").send()
        #expect(studio.chat(of: "q").draft == "Studio q")
        #expect(other.chat(of: "p").draft == "Office p")
        #expect(officeMac.requests == 0)
    }

    @Test func removingAHostDeletesItsDraftsEvenWithASendOnItsWay() async throws {
        let store = InMemoryPairedHostStore([phone.paired])
        let app = AppModel(.init(
            store: store, preferences: Preferences(UserDefaults(suiteName: "tests.\(UUID())")!),
            connect: { [mac] _ in mac.connect() }, demo: { DemoHostConnection() },
            pair: { [phone] _ in store.save(phone.paired); return phone.paired },
            deviceName: "Test iPhone", drafts: phone.store
        ))
        let host = try #require(app.hosts.first)
        try await eventually { host.snapshot != nil }
        let chat = host.chat(of: "p")
        let inbox = InboxModel(host: host)
        inbox.setOwnWords("Green", for: try #require(inbox.open.first { $0.id == "a" }))
        chat.draft = "Secret"
        chat.attach(try photo(side: 50))
        app.leftForeground()
        #expect(phone.files.count == 3)
        mac.fail { _ in .held }
        let sending = Task { await chat.send() }
        try await eventually { mac.requests == 1 }

        app.remove(phone.paired.id)
        #expect(phone.files.isEmpty)
        mac.resume()
        await sending.value
        chat.draft = "More"
        app.leftForeground()
        #expect(phone.files.isEmpty, "a conversation still open writes nothing again")
        #expect(mac.sends.isEmpty, "and sends nothing more")
    }

    @Test func theDemoWritesNothing() async throws {
        let demo = LiveHost(id: .demo, paired: nil, lastSeen: nil, drafts: phone.store, connect: { DemoHostConnection() })
        try await eventually { demo.snapshot != nil }
        demo.chat(of: "demo-tide-alerts").draft = "Hello"
        #expect(demo.chat(of: "demo-tide-alerts").draft == "Hello", "kept in memory")
        phone.store.saveAll()
        #expect(phone.files.isEmpty)
    }

    // MARK: - The size limit

    @Test func theOldestPhotosOverTheLimitAreRemovedAndThePersonIsTold() async throws {
        let photo = try photo(side: 200)
        phone.limit = photo.jpeg.count * 2
        let host = try await phone.launch()
        let chat = host.chat(of: "p")
        chat.attach(photo)
        host.chat(of: "q").attach(photo)
        #expect(chat.removedPhotos.isEmpty)
        host.chat(of: "q").attach(photo)
        #expect(chat.photos.isEmpty)
        #expect(chat.removedPhotos == ["Photo 1.jpg"])
        #expect(host.chat(of: "q").photos.count == 2)

        let later = try await phone.leaveAndRelaunch()
        #expect(phone.files.count { $0.hasSuffix(".jpg") } == 2)
        #expect(later.chat(of: "p").removedPhotos == ["Photo 1.jpg"], "still told after a relaunch")
        later.chat(of: "p").dismissLosses()
        #expect(try await phone.leaveAndRelaunch().chat(of: "p").removedPhotos.isEmpty)
    }

    @Test func aPhotoOfAnUnsentMessageIsNotRemovedToMakeRoom() async throws {
        let photo = try photo(side: 200)
        phone.limit = photo.jpeg.count
        mac.failSend(.replyLost)
        let host = try await phone.launch()
        host.chat(of: "p").attach(photo)
        await host.chat(of: "p").send()
        host.chat(of: "q").attach(photo)
        #expect(host.chat(of: "p").photos.count == 1)
        #expect(host.chat(of: "q").photos.isEmpty)
        #expect(host.chat(of: "q").removedPhotos == ["Photo 1.jpg"])
        mac.fail(nil)
        await host.chat(of: "p").send()
        #expect(mac.posted.count == 1)
    }

    // MARK: - Inbox

    private func item(_ id: String, in model: InboxModel) throws -> InboxItem {
        try #require(model.open.first { $0.id == id })
    }

    @Test func aRelaunchRestoresAnAnswerInOwnWordsWithoutSendingIt() async throws {
        let first = InboxModel(host: try await phone.launch())
        first.setOwnWords("Neither, use gr", for: try item("a", in: first))
        let model = InboxModel(host: try await phone.leaveAndRelaunch())
        #expect(model.ownWords(for: try item("a", in: model)) == "Neither, use gr")
        #expect(model.ownWords(for: try item("b", in: model)).isEmpty)
        #expect(model.unsentAnswer(to: try item("a", in: model)) == nil)
        #expect(mac.requests == 0)

        model.setOwnWords("", for: try item("a", in: model))
        phone.store.saveAll()
        #expect(phone.files.isEmpty)
    }

    @Test func aChoiceThatDidNotArriveIsShownAfterARelaunchAndGoesOnlyWithATap() async throws {
        mac.fail { _ in .held }
        let first = InboxModel(host: try await phone.launch())
        let choosing = Task { await first.answer(try item("a", in: first), with: "Blue") }
        try await eventually { mac.requests == 1 }

        let model = InboxModel(host: try await phone.relaunch())
        mac.fail(nil)
        #expect(model.unsentAnswer(to: try item("a", in: model)) == "Blue")
        try await Task.sleep(for: .milliseconds(50))
        #expect(mac.requests == 1)
        await model.sendUnsent(try item("a", in: model))
        #expect(mac.answered == ["a": "Blue"])
        #expect(model.history.first?.outcome == .chose("Blue"))
        phone.store.saveAll()
        #expect(phone.files.isEmpty)
        mac.resume()
        _ = await choosing.result
    }

    @Test func anApprovalThatDidNotArriveGoesAgainAsAnApproval() async throws {
        mac.fail { _ in .lost }
        let first = InboxModel(host: try await phone.launch())
        await first.approve(try item("publish", in: first))
        mac.fail(nil)
        let model = InboxModel(host: try await phone.relaunch())
        await model.sendUnsent(try item("publish", in: model))
        #expect(mac.answered == ["publish": "approved"])
        #expect(model.history.first?.outcome == .approved)
    }

    @Test func anAnswerWhoseReplyWasLostBeforeARelaunchShowsAsAnswered() async throws {
        mac.fail { _ in .lost }
        let first = InboxModel(host: try await phone.launch())
        await first.answer(try item("a", in: first), with: "Red")
        mac.fail(nil)
        let model = InboxModel(host: try await phone.relaunch())
        let question = try item("a", in: model)
        mac.resolveOnMac("a")
        await model.sendUnsent(question)
        #expect(model.errors["a"] == nil)
        #expect(model.history.first?.outcome == .alreadyAnswered)
    }

    @Test func anAnswerIsAlreadyAnsweredOnlyWhenItWasSentFromHereBefore() async throws {
        mac.fail { _ in .replyLost }
        let first = InboxModel(host: try await phone.launch())
        let host = try await phone.relaunch()
        let model = InboxModel(host: host)
        let question = try item("a", in: model)
        // Both launches' screens read the snapshot before the answer.
        await first.answer(question, with: "Red")
        await model.answer(question, with: "Red")
        #expect(model.errors["a"] == "Request already resolved; stale answer rejected", "never sent from here, so it is an error")

        mac.resolveOnMac("b")
        mac.fail { _ in .lost }
        let other = try item("b", in: model)
        await model.answer(other, with: "Red")
        mac.fail(nil)
        await model.answer(other, with: "Red")
        #expect(model.errors["b"] == nil)
        #expect(model.history.first?.id == "b")
        #expect(model.history.first?.outcome == .alreadyAnswered)
    }

    @Test func dismissingAnItemOrItsLeavingTheInboxDeletesItsAnswer() async throws {
        let model = InboxModel(host: try await phone.launch())
        model.setOwnWords("Hm", for: try item("a", in: model))
        model.setOwnWords("Well", for: try item("b", in: model))
        phone.store.saveAll()
        #expect(phone.files.count == 2)
        await model.dismiss(try item("a", in: model))
        phone.store.saveAll()
        #expect(phone.files.count == 1)

        mac.resolveOnMac("b")
        let later = InboxModel(host: try await phone.leaveAndRelaunch())
        #expect(later.open.map(\.id) == ["publish"])
        phone.store.saveAll()
        #expect(phone.files.isEmpty)
    }
}
