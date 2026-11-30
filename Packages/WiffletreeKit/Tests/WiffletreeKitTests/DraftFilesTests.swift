import Foundation
import Synchronization
import Testing
@testable import WiffletreeKit

struct DraftFilesTests {
    private let root = URL.temporaryDirectory.appending(path: "drafts-\(UUID())", directoryHint: .isDirectory)
    private let key = DraftKey(host: KeyID(publicKey: DeviceKey().publicKey), projectID: "../../p")
    private let photo = SavedDraft.Photo(id: UUID(), name: "Photo 1.jpg", size: 3, addedAt: Date(timeIntervalSince1970: 1), uploadID: "u", stored: 2)

    private var draft: SavedDraft {
        SavedDraft(
            text: "Hello", photos: [photo], photosNamed: 1,
            unsent: UnsentMessage(recipient: "s", body: "Hello", uploads: ["u"]), removedPhotos: ["Photo 0.jpg"]
        )
    }

    /// What a new launch reads.
    private func read() -> DraftFiles.Contents { DraftFiles(root: root).read() }

    private func write(_ draft: SavedDraft, photos: [UUID: Data] = [:], to files: DraftFiles) async -> Bool {
        await withCheckedContinuation { done in files.write(draft, of: key, photos: photos) { done.resume(returning: $0) } }
    }

    private func draftFile() throws -> URL {
        let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return try #require(all.first { $0.lastPathComponent == "draft.json" })
    }

    @Test func keepsADraftItsPhotosAndAnAnswer() async throws {
        let files = DraftFiles(root: root)
        let draft = draft
        #expect(await write(draft, photos: [photo.id: Data("jpg".utf8)], to: files))
        let answer = SavedAnswer(ownWords: "Gre", unsent: "Red")
        _ = await withCheckedContinuation { done in files.write(answer, to: "a/b", on: key.host) { done.resume(returning: $0) } }

        let later = DraftFiles(root: root)
        let contents = later.read()
        #expect(contents.drafts == [key: draft])
        #expect(contents.answers == [key.host: ["a/b": answer]])
        #expect(later.photo(photo.id, of: key) == Data("jpg".utf8))
        #expect(!later.hasUnread)
    }

    @Test func isExcludedFromBackupsAndStaysInItsFolder() async throws {
        #expect(await write(draft, photos: [photo.id: Data("jpg".utf8)], to: DraftFiles(root: root)))
        #expect(try root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(try draftFile().path.contains(root.lastPathComponent + "/" + key.host.hex), "a project's id is only a name")
    }

    @Test func aPhotoThatIsMissingFailsTheWrite() async {
        #expect(await !write(draft, to: DraftFiles(root: root)))
    }

    @Test(arguments: ["", "{", "[]", #"{"version": 0, "key": 1, "value": {}}"#, #"{"version": 1, "text": "Hello"}"#])
    func aCorruptOrOlderFileIsKeptAside(_ contents: String) async throws {
        #expect(await write(draft, photos: [photo.id: Data("jpg".utf8)], to: DraftFiles(root: root)))
        try Data(contents.utf8).write(to: draftFile())
        let files = DraftFiles(root: root)
        #expect(files.read().drafts.isEmpty)
        #expect(!files.hasUnread)
        #expect(files.photo(photo.id, of: key) == nil)
        #expect(try draftFile().path.contains("/aside/"))
        #expect(files.asideSize == contents.utf8.count + 3)
        #expect(await write(SavedDraft(text: "Again"), to: files))
        #expect(read().drafts[key]?.text == "Again")
        #expect(files.asideSize == contents.utf8.count + 3, "and stays there")

        #expect(!files.hasRemovedAside(of: key))
        files.trimAside(to: 0)
        #expect(files.asideSize == 0)
        #expect(files.hasRemovedAside(of: key))
        files.forgetRemovedAside(of: key)
        #expect(!files.hasRemovedAside(of: key))
    }

    @Test func aFileOfAnotherVersionIsKeptAside() async throws {
        #expect(await write(SavedDraft(text: "Hello"), to: DraftFiles(root: root)))
        let file = try draftFile()
        let json = try String(contentsOf: file, encoding: .utf8)
        try json.replacingOccurrences(of: #""version":1"#, with: #""version":2"#).write(to: file, atomically: true, encoding: .utf8)
        #expect(read().drafts.isEmpty)
        #expect(try String(contentsOf: draftFile(), encoding: .utf8).contains("Hello"))
    }

    @Test func anEmptyDraftAndARemovedHostLeaveNoFiles() async throws {
        let files = DraftFiles(root: root)
        #expect(await write(draft, photos: [photo.id: Data("jpg".utf8)], to: files))
        #expect(await write(SavedDraft(), to: files))
        #expect(read().drafts.isEmpty)
        #expect(await write(draft, photos: [photo.id: Data("jpg".utf8)], to: files))
        files.remove(key.host)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    // MARK: - Interruptions

    /// The app's files until iOS ends it: the reads it refuses, and how many changes it allows.
    private final class Phone: Sendable {
        let root = URL.temporaryDirectory.appending(path: "drafts-\(UUID())", directoryHint: .isDirectory)
        private let refused = Mutex<Set<String>>([])
        private let left = Mutex(Int.max)
        private let kept = Mutex<String?>(nil)

        /// Refuses to let the file be changed or deleted.
        func keep(_ file: String?) {
            kept.withLock { $0 = file }
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        /// A launch that ends once it has made `changes`.
        func launch(endingAfter changes: Int = .max) -> DraftFiles {
            left.withLock { $0 = changes }
            return DraftFiles(root: root, reader: .init(
                data: { [self] url in
                    if refused.withLock({ $0.contains { url.path.hasSuffix($0) } }) { throw CocoaError(.fileReadNoPermission) }
                    return try Data(contentsOf: url)
                },
                willChange: { [self] url in
                    if let kept = kept.withLock({ $0 }), url.path.hasSuffix(kept) { throw CocoaError(.fileWriteNoPermission) }
                    try left.withLock { left in
                        guard left > 0 else { throw CocoaError(.userCancelled) }
                        left -= 1
                    }
                }
            ))
        }

        /// Whether the launch was ended before it was done.
        var wasEnded: Bool { left.withLock { $0 == 0 } }

        var files: [String] {
            (FileManager.default.subpaths(atPath: root.path) ?? []).filter {
                FileManager.default.contents(atPath: root.appending(path: $0).path) != nil
            }
        }

        var photos: [String] { files.filter { $0.hasSuffix(".jpg") } }
        var asides: [String] { files.filter { $0.contains("/aside/") } }

        func lock() {
            refused.withLock { [files = Set(files)] in $0 = files }
        }

        func refuse(_ file: String) {
            refused.withLock { $0 = [file] }
        }

        func unlock() {
            refused.withLock { $0 = [] }
        }
    }

    private let photos = (1...3).map {
        SavedDraft.Photo(id: UUID(), name: "Photo \($0).jpg", size: 3, addedAt: Date(timeIntervalSince1970: 1), uploadID: "u\($0)", stored: 0)
    }

    private var bytes: [UUID: Data] { Dictionary(uniqueKeysWithValues: photos.map { ($0.id, Data("jpg".utf8)) }) }

    private var full: SavedDraft { SavedDraft(text: "Sent", photos: photos, photosNamed: 3) }

    /// Runs `scenario` ended after each number of changes it makes, until it is not ended.
    private func endingAtEachStep(atLeast steps: Int, _ scenario: (Int) async throws -> Bool) async throws {
        var step = 0
        while try await scenario(step) { step += 1 }
        #expect(step >= steps, "the steps were really there")
    }

    @Test func anInterruptedDeleteIsFinishedAndLeavesNoPhotoAside() async throws {
        try await endingAtEachStep(atLeast: 5) { step in
            let phone = Phone()
            #expect(await write(full, photos: bytes, to: phone.launch()))
            let files = phone.launch(endingAfter: step)
            _ = files.read()
            let deleted = await write(SavedDraft(), to: files)
            // The launch that finishes it is ended too, after each of its own steps.
            for again in 0...5 { _ = phone.launch(endingAfter: again).read() }
            let contents = phone.launch().read()
            if step == 0 {
                #expect(contents.drafts[key] == full && phone.photos.count == 3, "nothing happened yet")
            } else {
                #expect(contents.drafts.isEmpty)
                #expect(phone.files.isEmpty, "step \(step) left \(phone.files)")
            }
            #expect(phone.asides.isEmpty)
            return !deleted
        }
    }

    @Test func photosOfASentMessageGoWhenTheirDeleteIsInterruptedAndTextIsLeft() async throws {
        try await endingAtEachStep(atLeast: 4) { step in
            let phone = Phone()
            #expect(await write(full, photos: bytes, to: phone.launch()))
            let files = phone.launch(endingAfter: step)
            _ = files.read()
            _ = await write(SavedDraft(text: "Next"), to: files)
            let ended = phone.wasEnded
            let contents = phone.launch().read()
            #expect(contents.drafts[key]?.text == (step == 0 ? "Sent" : "Next"))
            #expect(phone.photos.count == (step == 0 ? 3 : 0))
            #expect(phone.asides.isEmpty)
            return ended
        }
    }

    @Test(arguments: [false, true])
    func anInterruptedFirstSaveLeavesAllOrNothing(beside: Bool) async throws {
        try await endingAtEachStep(atLeast: 5) { step in
            let phone = Phone()
            let before = beside ? 1 : 0
            if beside {
                #expect(await write(SavedDraft(text: "Older"), to: phone.launch()))
                phone.lock()
            }
            let files = phone.launch(endingAfter: step)
            _ = files.read()
            let saved = await write(full, photos: bytes, to: files)
            for again in 0...5 { _ = phone.launch(endingAfter: again).read() }
            let contents = phone.launch().read()
            #expect(contents.drafts[key] == (saved ? full : nil))
            #expect(phone.files.count == before + (saved ? 4 : 0), "step \(step) left \(phone.files)")
            #expect(phone.asides.isEmpty)
            return !saved
        }
    }

    /// "Older" with a photo, and "Newer" with another written beside it while it was locked.
    private func lockedPair(on phone: Phone) async {
        #expect(await write(SavedDraft(text: "Older", photos: [photos[0]], photosNamed: 1), photos: bytes, to: phone.launch()))
        phone.lock()
        let files = phone.launch()
        _ = files.read()
        #expect(await write(SavedDraft(text: "Newer", photos: [photos[1]], photosNamed: 2), photos: bytes, to: files))
        phone.unlock()
    }

    @Test func anInterruptedMergeShowsTheWordsOnce() async throws {
        try await endingAtEachStep(atLeast: 5) { step in
            let phone = Phone()
            await lockedPair(on: phone)
            let files = phone.launch(endingAfter: step)
            let merged = try #require(files.read().drafts[key])
            let saved = await write(merged, to: files)
            // The launch that finds both is ended too.
            for again in 0...4 { _ = phone.launch(endingAfter: again).read() }
            let later = phone.launch()
            let contents = later.read()
            #expect(contents.drafts[key]?.text == "Older\n\nNewer", "step \(step)")
            #expect(contents.drafts[key]?.photos.map(\.id) == [photos[0].id, photos[1].id])
            #expect(photos.prefix(2).allSatisfy { later.photo($0.id, of: key) != nil })
            #expect(phone.asides.isEmpty)
            #expect(await write(try #require(contents.drafts[key]), to: later))
            #expect(phone.files.count == 3)
            return !saved
        }
    }

    @Test func aMergeInTheLaunchThatWroteBesideIsFoundOutToo() async throws {
        try await endingAtEachStep(atLeast: 5) { step in
            let phone = Phone()
            #expect(await write(SavedDraft(text: "Older", photos: [photos[0]], photosNamed: 1), photos: bytes, to: phone.launch()))
            phone.lock()
            let files = phone.launch()
            _ = files.read()
            let newer = SavedDraft(text: "Newer", photos: [photos[1]], photosNamed: 2)
            #expect(await write(newer, photos: bytes, to: files))
            phone.unlock()
            let merged = newer.merging(older: try #require(files.read().drafts[key]))
            _ = phone.launch(endingAfter: step)
            let saved = await write(merged, to: files)
            let contents = phone.launch().read()
            #expect(contents.drafts[key]?.text == "Older\n\nNewer", "step \(step)")
            #expect(contents.drafts[key]?.photos.count == 2)
            #expect(phone.asides.isEmpty)
            return !saved
        }
    }

    /// A merged draft that itself was written beside a file that stays locked, then merged again.
    @Test func partsMergedTwiceShowOnce() async throws {
        try await endingAtEachStep(atLeast: 3) { step in
            let phone = Phone()
            #expect(await write(SavedDraft(text: "One"), to: phone.launch()))
            phone.lock()
            let second = phone.launch()
            _ = second.read()
            #expect(await write(SavedDraft(text: "Two"), to: second))
            // "Two" is read and written again beside "One", and its first part stays.
            let third = phone.launch(endingAfter: 2)
            #expect(third.read().drafts[key]?.text == "Two")
            _ = await write(SavedDraft(text: "Two, three"), to: third)
            phone.unlock()
            let fourth = phone.launch(endingAfter: step)
            let merged = try #require(fourth.read().drafts[key])
            #expect(merged.text == "One\n\nTwo, three")
            let saved = await write(merged, to: fourth)
            #expect(phone.launch().read().drafts[key]?.text == "One\n\nTwo, three", "step \(step)")
            return !saved
        }
    }

    /// "Two" written beside the locked "One", then merged into "Two, three" beside it, and left there.
    private func mergedBeside(on phone: Phone) async throws -> String {
        #expect(await write(SavedDraft(text: "One"), to: phone.launch()))
        phone.lock()
        let second = phone.launch()
        _ = second.read()
        #expect(await write(SavedDraft(text: "Two"), to: second))
        let part = try #require(phone.files.first { $0.contains("+") })
        let third = phone.launch(endingAfter: 2)
        _ = third.read()
        #expect(await !write(SavedDraft(text: "Two, three"), to: third))
        return part
    }

    @Test func aPartMergedBeforeIsRecognisedEvenWhenWhatItWasMergedIntoIsGone() async throws {
        let phone = Phone()
        let part = try await mergedBeside(on: phone)
        // The part can't be read while the one it was merged into is merged on and deleted.
        phone.refuse(part)
        let fourth = phone.launch()
        let merged = try #require(fourth.read().drafts[key])
        #expect(await write(merged, to: fourth))
        phone.unlock()
        let contents = phone.launch().read()
        #expect(contents.drafts[key]?.text == merged.text)
        #expect(!phone.files.contains(part))
    }

    @Test func emptyingADraftBringsNoMergedPartBackThatCouldNotBeDeleted() async throws {
        let phone = Phone()
        let part = try await mergedBeside(on: phone)
        phone.unlock()
        phone.keep(part)
        let files = phone.launch()
        _ = files.read()
        #expect(await !write(SavedDraft(), to: files), "it is tried again")
        let later = phone.launch().read().drafts[key]?.text
        #expect(later == nil || later?.contains("three") == true, "the older words never come back by themselves")
        phone.keep(nil)
        let last = phone.launch()
        _ = last.read()
        #expect(await write(SavedDraft(), to: last))
        #expect(phone.files.isEmpty)
    }

    @Test func theMergedDraftGoesOnlyAfterThePartsMergedIntoIt() async throws {
        let phone = Phone()
        await lockedPair(on: phone)
        let part = try #require(phone.files.first { $0.contains("+") && $0.hasSuffix("draft.json") })
        let first = phone.launch(endingAfter: 2)
        let merged = try #require(first.read().drafts[key])
        #expect(await !write(merged, to: first))
        phone.keep(part)
        let files = phone.launch()
        #expect(files.read().drafts[key]?.text == "Older\n\nNewer")
        #expect(await !write(SavedDraft(), to: files))
        #expect(phone.launch().read().drafts[key]?.text == "Older\n\nNewer", "not the part by itself")
    }

    private func save(_ words: String, to files: DraftFiles) async -> Bool {
        await withCheckedContinuation { done in
            files.write(SavedAnswer(ownWords: words), to: "a", on: key.host) { done.resume(returning: $0) }
        }
    }

    @Test func anInterruptedMergeOfAnAnswerShowsTheWordsOnce() async throws {
        try await endingAtEachStep(atLeast: 2) { step in
            let phone = Phone()
            #expect(await save("Older", to: phone.launch()))
            phone.lock()
            let second = phone.launch()
            _ = second.read()
            #expect(await save("Newer", to: second))
            phone.unlock()
            let files = phone.launch(endingAfter: step)
            let merged = try #require(files.read().answers[key.host]?["a"])
            let saved = await save(merged.ownWords, to: files)
            #expect(phone.launch().read().answers[key.host]?["a"]?.ownWords == "Older\n\nNewer", "step \(step)")
            #expect(phone.asides.isEmpty)
            return !saved
        }
    }

    // MARK: - Removing a host

    /// A host's draft with photos, and a file of its that was set aside.
    private func fill(_ key: DraftKey, on phone: Phone) async throws {
        let files = phone.launch()
        _ = await withCheckedContinuation { done in
            files.write(SavedDraft(text: "Corrupt"), of: DraftKey(host: key.host, projectID: "c"), photos: [:]) { done.resume(returning: $0) }
        }
        let corrupt = try #require(phone.files.first { $0.hasPrefix(key.host.hex) && $0.hasSuffix("draft.json") })
        try Data("{}".utf8).write(to: phone.root.appending(path: corrupt))
        let later = phone.launch()
        _ = later.read()
        _ = await withCheckedContinuation { done in
            later.write(full, of: key, photos: bytes) { done.resume(returning: $0) }
        }
        #expect(phone.files.count { $0.hasPrefix(key.host.hex) } == 5)
    }

    /// Waits for what a launch does by itself.
    private func settle(_ files: DraftFiles) {
        _ = files.hasUnread
    }

    @Test func aRemovalInterruptedAtAnyStepIsFinishedByTheNextLaunch() async throws {
        try await endingAtEachStep(atLeast: 8) { step in
            let phone = Phone()
            try await fill(key, on: phone)
            phone.launch(endingAfter: step).remove(key.host)
            let ended = phone.wasEnded
            if step > 0 { #expect(!phone.files.contains { $0.hasPrefix(key.host.hex) }, "the folder moved as one") }
            // A launch that can't delete it all changes nothing else, and the next one tries again.
            let failing = phone.launch(endingAfter: 1)
            #expect(failing.read().drafts.isEmpty == (step > 0))
            settle(failing)
            let next = phone.launch()
            #expect(next.read().drafts.isEmpty == (step > 0))
            settle(next)
            #expect(phone.files.isEmpty == (step > 0), "step \(step) left \(phone.files)")
            #expect(try FileManager.default.contentsOfDirectory(atPath: phone.root.path).count == (step > 0 ? 0 : 1))
            return ended
        }
    }

    @Test func whatARemovalLeftIsNeverShownAfterPairingTheSameMacAgain() async throws {
        let phone = Phone()
        try await fill(key, on: phone)
        phone.launch(endingAfter: 1).remove(key.host)
        #expect(phone.photos.count == 3, "interrupted before anything was deleted")
        // Paired again in a launch that can't delete it either.
        let files = phone.launch(endingAfter: 0)
        #expect(files.read().drafts.isEmpty)
        settle(files)
        #expect(phone.photos.count == 3)
        #expect(photos.allSatisfy { files.photo($0.id, of: key) == nil })
        #expect(files.asideSize == 0)
        files.trimAside(to: 0)
        #expect(!files.hasRemovedAside(of: key))
        let later = phone.launch()
        #expect(later.read().drafts.isEmpty)
        settle(later)
        #expect(await write(SavedDraft(text: "New"), to: later))
        #expect(phone.launch().read().drafts == [key: SavedDraft(text: "New")])
        #expect(phone.photos.isEmpty)
    }

    @Test func removingAHostAndFinishingItTouchNothingElse() async throws {
        let phone = Phone()
        let other = DraftKey(host: KeyID(publicKey: DeviceKey().publicKey), projectID: "p")
        try await fill(key, on: phone)
        try await fill(other, on: phone)
        // Names that are only like those of removed hosts.
        let id = UUID().uuidString
        let names = ["removed-", "removed-x", "removed-\(id)x", "xremoved-\(id)", "removed-\(id.lowercased())", "Removed-\(UUID().uuidString)"]
        for name in names {
            let folder = phone.root.appending(path: name, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: folder.appending(path: "kept"))
        }
        // One with a removed host's name, but outside the drafts folder's first level.
        let inside = phone.root.appending(path: "\(other.host.hex)/aside/removed-\(id)")
        try Data().write(to: inside)
        let before = Set(phone.files.filter { !$0.hasPrefix(key.host.hex) })
        phone.launch(endingAfter: 1).remove(key.host)
        let files = phone.launch()
        #expect(files.read().drafts == [other: full])
        settle(files)
        #expect(Set(phone.files) == before)
        #expect(before.count == 12)
    }

    @Test func aPartIsNotDeletedWhileTheOneItWasMergedIntoCantBeRead() async throws {
        let phone = Phone()
        await lockedPair(on: phone)
        // Ended after the merged draft was written and before the part beside it went.
        let files = phone.launch(endingAfter: 2)
        let merged = try #require(files.read().drafts[key])
        #expect(await !write(merged, to: files))
        let own = try #require(phone.photos.first { !$0.contains("+") })
        let before = phone.files
        phone.lock()
        let locked = phone.launch()
        #expect(locked.read().drafts.isEmpty)
        #expect(phone.files == before)

        // Only a photo of the merged draft is refused.
        phone.refuse(own)
        let partly = phone.launch()
        #expect(partly.read().drafts.isEmpty, "its words would show twice once it can be read")
        #expect(partly.hasUnread(key))
        #expect(phone.files == before)
        phone.unlock()
        #expect(partly.read().drafts[key]?.text == "Older\n\nNewer")
    }

    // MARK: - Merging

    @Test func mergingLosesNeitherText() {
        let merged = { (older: String, newer: String) in SavedDraft(text: newer).merging(older: SavedDraft(text: older)).text }
        #expect(merged("look", "ok") == "look\n\nok", "even when one is within the other")
        #expect(merged("ok", "look") == "ok\n\nlook")
        #expect(merged("a", "a\n\nb") == "a\n\nb", "once, when it was merged before")
        #expect(merged("", "b") == "b")
        #expect(merged("a", "") == "a")
    }

    @Test func mergingKeepsEveryPhotoUnderANameOfItsOwn() {
        let other = SavedDraft.Photo(id: UUID(), name: "Photo 1.jpg", size: 1, addedAt: Date(), uploadID: "v", stored: 0)
        let merged = SavedDraft(photos: [other, photo], photosNamed: 2).merging(older: SavedDraft(photos: [photo], photosNamed: 1))
        #expect(merged.photos.map(\.id) == [photo.id, other.id])
        #expect(merged.photos.map(\.name) == ["Photo 1.jpg", "Photo 2.jpg"])
    }

    @Test func mergingKeepsAnUnsentMessageApartAndOnce() {
        var older = draft
        older.unsent?.mayBeStored = true
        let merged = SavedDraft(text: "Next").merging(older: older)
        #expect(merged.unsent?.isSeparate == true)
        #expect(merged.unsent?.id == older.unsent?.id)
        #expect(merged.text == "Next")
        #expect(SavedDraft().merging(older: older) == older)
        // iOS ended the app after the merged draft was written and before the older was deleted.
        #expect(merged.merging(older: older).unsent == merged.unsent)
        #expect(merged.merging(older: older).text == "Next")
    }

    @Test func mergingAnAnswerKeepsBothWords() {
        let merged = SavedAnswer(ownWords: "b").merging(older: SavedAnswer(ownWords: "a", unsent: "Red"))
        #expect(merged == SavedAnswer(ownWords: "a\n\nb", unsent: "Red"))
    }
}
