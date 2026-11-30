import CryptoKit
import Foundation

/// The drafts on disk, by default in Application Support: for each host a folder, and in it a
/// folder per project, with the draft and its photos, and a file per Inbox answer. They are
/// protected until the first unlock and left out of backups.
///
/// A file iOS would not let be read is never overwritten, deleted or pruned. What is written
/// meanwhile goes beside it, as `name+id`, until `read()` can merge both. A file this version does
/// not understand moves to the host's `aside` folder.
///
/// A project's folder holds a draft only while `draft.json` is there: it is written after the photos
/// and deleted before them, so a folder without it is a save or a delete that was interrupted, which
/// `read()` finishes by deleting it. A merged part names those merged into it, so one that is still
/// there after an interruption is deleted rather than merged again.
///
/// Reads and writes happen in the order they are asked for, writes off the caller's thread.
public final class DraftFiles: Sendable {
    /// How files are read, so tests can refuse as iOS does before the first unlock, and what is
    /// told before each change to them, so tests can end the app there.
    public struct Reader: Sendable {
        public var data: @Sendable (URL) throws -> Data
        public var list: @Sendable (URL) throws -> [URL]
        public var willChange: @Sendable (URL) throws -> Void

        public init(
            data: @escaping @Sendable (URL) throws -> Data = { try Data(contentsOf: $0, options: .mappedIfSafe) },
            list: @escaping @Sendable (URL) throws -> [URL] = {
                try FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)
            },
            willChange: @escaping @Sendable (URL) throws -> Void = { _ in }
        ) {
            self.data = data
            self.list = list
            self.willChange = willChange
        }
    }

    /// What could be read that was not before, all but the photos' bytes.
    public struct Contents: Sendable {
        public var drafts: [DraftKey: SavedDraft] = [:]
        public var answers: [KeyID: [String: SavedAnswer]] = [:]
    }

    /// A file's contents, with what its hashed name cannot say.
    private struct Envelope<Key: Codable, Value: Codable>: Codable {
        let version: Int
        let key: Key
        let value: Value
        let written: Written
    }

    /// Which write a part came from, and the writes of other parts that were merged into it.
    private struct Written: Codable {
        var id = UUID()
        var merged: Set<UUID> = []
    }

    private struct Header: Decodable {
        let written: Written
    }

    private enum Found<Key, Value> {
        case value(Key, Value)
        case unreadable
        case missing
        /// Corrupt or of another version.
        case unknown
    }

    /// By path: an item is a project's folder or an answer's file, and its parts are that and
    /// those beside it.
    private struct State {
        /// Parts already handed over or written here, which are not read again.
        var known: Set<String> = []
        /// Items with a part that could not be read.
        var unreadItems: Set<String> = []
        /// Folders that could not be listed.
        var unreadFolders: Set<String> = []
        /// Parts read, which the item's next write replaces.
        var replaceable: [String: [URL]] = [:]
        /// Where an item is written while a part of it cannot be read.
        var beside: [String: URL] = [:]
        /// Parts' writes, by path.
        var written: [String: Written] = [:]
        /// The writes merged into a part that was read, whose parts go.
        var merged: Set<UUID> = []
        /// This launch has deleted, or tried to, what interrupted removals of hosts left.
        var hasFinishedRemovals = false
    }

    private static let version = 1
    private static let removedHostPrefix = "removed-"
    private static let draftName = "draft.json"
    private static let answersName = "answers"
    private static let asideName = "aside"
    private static let removedSuffix = ".removed"

    private let root: URL
    private let reader: Reader
    private let queue = DispatchQueue(label: "com.vyttle.wiffletree.drafts", qos: .userInitiated)
    /// Used only on `queue`.
    private nonisolated(unsafe) var state = State()

    public init(
        root: URL = URL.applicationSupportDirectory.appending(path: "Wiffletree/Drafts", directoryHint: .isDirectory),
        reader: Reader = Reader()
    ) {
        self.root = root
        self.reader = reader
    }

    // MARK: - Reading

    /// Reads what was not read yet: everything at first, and later what could not be.
    public func read() -> Contents {
        queue.sync {
            if !state.hasFinishedRemovals {
                state.hasFinishedRemovals = true
                queue.async { self.finishRemovals() }
            }
            state.unreadItems = []
            state.unreadFolders = []
            var contents = Contents()
            for host in children(of: root) {
                guard let id = KeyID(hex: host.lastPathComponent) else { continue }
                let folders = children(of: host).filter { ![Self.answersName, Self.asideName].contains($0.lastPathComponent) }
                for part in mergedLast(folders, holding: Self.draftName) {
                    guard let (key, draft) = read(part, of: host, holding: Self.draftName, DraftKey.self, SavedDraft.self, check: { draft in
                        draft.photos.contains { self.isUnreadable(self.photoURL($0.id, in: part)) }
                    }) else { continue }
                    contents.drafts[key] = contents.drafts[key].map { draft.merging(older: $0) } ?? draft
                    removePhotos(in: part, except: draft)
                }
                let answers = host.appending(path: Self.answersName, directoryHint: .isDirectory)
                for part in mergedLast(children(of: answers), holding: nil) {
                    guard let (item, answer) = read(part, of: host, holding: nil, String.self, SavedAnswer.self, check: { _ in false }) else { continue }
                    let older = contents.answers[id]?[item]
                    contents.answers[id, default: [:]][item] = older.map { answer.merging(older: $0) } ?? answer
                }
            }
            return contents
        }
    }

    /// Whether `read()` left something it could not read.
    public var hasUnread: Bool {
        queue.sync { !state.unreadItems.isEmpty || !state.unreadFolders.isEmpty }
    }

    /// Whether there may be a draft for the project that could not be read.
    public func hasUnread(_ key: DraftKey) -> Bool {
        queue.sync { isUnread(folder(of: key)) }
    }

    public func photo(_ id: UUID, of key: DraftKey) -> Data? {
        queue.sync {
            let item = folder(of: key)
            let folders = [item] + (state.replaceable[item.path] ?? []) + [state.beside[item.path]].compactMap(\.self)
            return folders.lazy.compactMap { try? self.reader.data(self.photoURL(id, in: $0)) }.first
        }
    }

    /// What the part holds unless it was read before, remembering whether it can be.
    private func read<Key: Codable, Value: Codable>(
        _ part: URL, of host: URL, holding name: String?, _: Key.Type, _: Value.Type, check isUnreadable: (Value) -> Bool
    ) -> (Key, Value)? {
        guard !state.known.contains(part.path) else { return nil }
        let item = item(of: part)
        let file = name.map { part.appending(path: $0) } ?? part
        let written = header(of: file)?.written
        var found: Found<Key, Value> = decode(file)
        if case .value(_, let value) = found, isUnreadable(value) { found = .unreadable }
        switch found {
        case .value where written.map { state.merged.contains($0.id) } == true:
            do {
                try remove(part)
            } catch {
                // The item's next write or delete tries again, before what it was merged into goes.
                state.written[part.path] = written
                state.replaceable[item.path, default: []].append(part)
            }
        case .value(let key, let value):
            state.written[part.path] = written
            state.merged.formUnion(written?.merged ?? [])
            state.known.insert(part.path)
            state.replaceable[item.path, default: []].append(part)
            return (key, value)
        case .unreadable:
            state.unreadItems.insert(item.path)
        case .missing:
            try? remove(part)
        case .unknown:
            do {
                try setAside(part, of: host)
            } catch {
                state.unreadItems.insert(item.path)
            }
        }
        return nil
    }

    private func decode<Key: Codable, Value: Codable>(_ file: URL) -> Found<Key, Value> {
        let data: Data
        do {
            data = try reader.data(file)
        } catch {
            return Self.isMissing(error) ? .missing : .unreadable
        }
        guard let envelope = try? JSONDecoder().decode(Envelope<Key, Value>.self, from: data), envelope.version == Self.version else {
            return .unknown
        }
        return .value(envelope.key, envelope.value)
    }

    private func isUnreadable(_ file: URL) -> Bool {
        do {
            _ = try reader.data(file)
            return false
        } catch {
            return !Self.isMissing(error)
        }
    }

    /// The project's folder or the answer's file a part belongs to: `name+id` belongs to `name`.
    private func item(of part: URL) -> URL {
        let name = part.lastPathComponent
        guard let plus = name.firstIndex(of: "+") else { return part }
        return part.deletingLastPathComponent().appending(path: String(name[..<plus]))
    }

    private func isUnread(_ item: URL) -> Bool {
        let folders = [item.deletingLastPathComponent(), item.deletingLastPathComponent().deletingLastPathComponent(), root]
        let isInUnreadFolder = folders.contains { state.unreadFolders.contains($0.path) }
        return state.unreadItems.contains(item.path) || (isInUnreadFolder && !state.known.contains(item.path))
    }

    private func header(of file: URL) -> Header? {
        (try? reader.data(file)).flatMap { try? JSONDecoder().decode(Header.self, from: $0) }
    }

    /// The parts oldest first, those merged into another of them after it. While that one can't be
    /// read they are left out: their words are in it, and would show twice once it can be.
    private func mergedLast(_ parts: [URL], holding name: String?) -> [URL] {
        let headers = Dictionary(uniqueKeysWithValues: parts.compactMap { part in
            header(of: name.map { part.appending(path: $0) } ?? part).map { (part.path, $0.written) }
        })
        let merged = headers.values.reduce(into: Set<UUID>()) { $0.formUnion($1.merged) }
        let isMerged = { (part: URL) in headers[part.path].map { merged.contains($0.id) } == true }
        let first = oldestFirst(parts.filter { !isMerged($0) })
        return first + parts.filter { part in
            guard isMerged(part), let id = headers[part.path]?.id else { return false }
            return state.merged.contains(id) || first.contains { headers[$0.path]?.merged.contains(id) == true && isWhole($0, holding: name) }
        }
    }

    /// Whether every photo of the draft in a folder can be read.
    private func isWhole(_ part: URL, holding name: String?) -> Bool {
        guard name != nil else { return true }
        guard case .value(_, let draft) = decode(part.appending(path: Self.draftName)) as Found<DraftKey, SavedDraft> else { return false }
        return !draft.photos.contains { isUnreadable(photoURL($0.id, in: part)) }
    }

    private func oldestFirst(_ files: [URL]) -> [URL] {
        files.map { ($0, Self.modified($0)) }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    // MARK: - Writing

    /// Writes the draft, deleting it when it is empty, and the photos it names that are not on
    /// disk yet. Tells `completion` whether all of it is now there.
    public func write(_ draft: SavedDraft, of key: DraftKey, photos: [UUID: Data], completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            completion(Self.succeeds {
                try replace(folder(of: key), isEmpty: draft.isEmpty) { target, replaced, written in
                    try prepare(target)
                    for photo in draft.photos {
                        let url = photoURL(photo.id, in: target)
                        guard !FileManager.default.fileExists(atPath: url.path) else { continue }
                        guard let bytes = photos[photo.id]
                            ?? replaced.lazy.compactMap({ try? self.reader.data(self.photoURL(photo.id, in: $0)) }).first
                        else { throw CocoaError(.fileNoSuchFile) }
                        try write(bytes, to: url)
                    }
                    try write(draft, key: key, written: written, to: target.appending(path: Self.draftName))
                    removePhotos(in: target, except: draft)
                }
            })
        }
    }

    /// Writes the answer, deleting it when it is empty.
    public func write(_ answer: SavedAnswer, to item: String, on host: KeyID, completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            completion(Self.succeeds {
                let file = folder(of: host).appending(path: Self.answersName, directoryHint: .isDirectory).appending(path: Self.fileName(item))
                try replace(file, isEmpty: answer.isEmpty) { target, _, written in
                    try prepare(target.deletingLastPathComponent())
                    try write(answer, key: item, written: written, to: target)
                }
            })
        }
    }

    /// Writes an item where nothing unread is, then deletes the parts it replaces, all of which
    /// were read and merged into it. A draft that is now empty goes the other way around, so that
    /// an older part never shows again once a newer one is gone.
    private func replace(
        _ item: URL, isEmpty: Bool, write: (_ target: URL, _ replaced: [URL], _ written: Written) throws -> Void
    ) throws {
        var replaced = state.replaceable[item.path] ?? []
        let target: URL
        if isUnread(item) {
            target = state.beside[item.path] ?? item.deletingLastPathComponent().appending(path: "\(item.lastPathComponent)+\(UUID().uuidString)")
            state.beside[item.path] = target
        } else {
            target = item
            if let beside = state.beside.removeValue(forKey: item.path) { replaced.append(beside) }
            state.replaceable[item.path] = replaced
        }
        // A part goes before the one it was merged into, which has more merged into it.
        let mergedCount = { (part: URL) in self.state.written[part.path]?.merged.count ?? 0 }
        let others = replaced.filter { $0.path != target.path }.sorted { mergedCount($0) < mergedCount($1) }
        if !isEmpty {
            let merged = others.compactMap { state.written[$0.path] }.reduce(into: Set<UUID>()) { $0.formUnion($1.merged.union([$1.id])) }
            let written = Written(merged: merged)
            try write(target, replaced, written)
            state.written[target.path] = written
            state.known.insert(target.path)
        }
        for part in others { try remove(part) }
        if isEmpty { try remove(target) }
        state.replaceable[item.path] = nil
    }

    /// Deletes everything of a host's before returning, after any write already asked for. Its folder
    /// first moves in one step to a name that is no host's, so what an interruption leaves is never
    /// shown again and goes at the next launch. The window left is an app ended after the host was
    /// forgotten and before that step, whose drafts stay and show if the same Mac is paired again.
    public func remove(_ host: KeyID) {
        queue.sync {
            let folder = folder(of: host)
            let removed = root.appending(path: Self.removedHostPrefix + UUID().uuidString, directoryHint: .isDirectory)
            do {
                try reader.willChange(folder)
                try FileManager.default.moveItem(at: folder, to: removed)
                try? remove(removed)
            } catch {
                try? remove(folder)
            }
            let isOther = { (path: String) in path != folder.path && !path.hasPrefix(folder.path + "/") }
            state.known = state.known.filter(isOther)
            state.unreadItems = state.unreadItems.filter(isOther)
            state.unreadFolders = state.unreadFolders.filter(isOther)
            state.replaceable = state.replaceable.filter { isOther($0.key) }
            state.beside = state.beside.filter { isOther($0.key) }
        }
    }

    /// Deletes what removing a host left when it was interrupted. What can't be deleted waits for the
    /// next launch.
    private func finishRemovals() {
        for folder in list(root) where Self.isRemovedHost(folder.lastPathComponent) { try? remove(folder) }
    }

    private static func isRemovedHost(_ name: String) -> Bool {
        guard name.hasPrefix(removedHostPrefix) else { return false }
        let id = String(name.dropFirst(removedHostPrefix.count))
        return UUID(uuidString: id)?.uuidString == id
    }

    // MARK: - Set aside

    /// How much the files set aside take.
    public var asideSize: Int {
        queue.sync { asides.reduce(0) { $0 + Self.size($1) } }
    }

    /// Deletes the oldest files set aside until at most `limit` bytes are left, noting whose.
    public func trimAside(to limit: Int) {
        queue.sync {
            let files = oldestFirst(asides)
            var size = files.reduce(0) { $0 + Self.size($1) }
            for file in files where size > limit {
                size -= Self.size(file)
                try? remove(file)
                try? write(Data(), to: file.appendingPathExtension("removed"))
            }
        }
    }

    /// Whether a draft of the project's that was set aside has been deleted to make room.
    public func hasRemovedAside(of key: DraftKey) -> Bool {
        queue.sync { !removedNotes(of: key).isEmpty }
    }

    public func forgetRemovedAside(of key: DraftKey) {
        queue.sync { removedNotes(of: key).forEach { try? remove($0) } }
    }

    private var asides: [URL] {
        list(root).filter { KeyID(hex: $0.lastPathComponent) != nil }.flatMap { list($0.appending(path: Self.asideName)) }.filter { !$0.lastPathComponent.hasSuffix(Self.removedSuffix) }
    }

    private func removedNotes(of key: DraftKey) -> [URL] {
        list(folder(of: key.host).appending(path: Self.asideName)).filter {
            $0.lastPathComponent.hasPrefix(Self.fileName(key.projectID)) && $0.lastPathComponent.hasSuffix(Self.removedSuffix)
        }
    }

    private func setAside(_ part: URL, of host: URL) throws {
        let aside = host.appending(path: Self.asideName, directoryHint: .isDirectory)
        try prepare(aside)
        try reader.willChange(part)
        try FileManager.default.moveItem(at: part, to: aside.appending(path: "\(item(of: part).lastPathComponent)+\(UUID().uuidString)"))
    }

    // MARK: - Files

    /// Readable after the first unlock, so a save made as the phone locks succeeds.
    private static let writing: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]

    private func folder(of host: KeyID) -> URL {
        root.appending(path: host.hex, directoryHint: .isDirectory)
    }

    private func folder(of key: DraftKey) -> URL {
        folder(of: key.host).appending(path: Self.fileName(key.projectID))
    }

    private func photoURL(_ id: UUID, in folder: URL) -> URL {
        folder.appending(path: id.uuidString + ".jpg")
    }

    /// A host chooses its ids, so they only name files hashed.
    private static func fileName(_ id: String) -> String {
        Data(SHA256.hash(data: Data(id.utf8))).hex
    }

    private func prepare(_ folder: URL) throws {
        if !FileManager.default.fileExists(atPath: folder.path) { try reader.willChange(folder) }
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        var root = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
    }

    private func write(_ value: some Codable, key: some Codable, written: Written, to url: URL) throws {
        try write(JSONEncoder().encode(Envelope(version: Self.version, key: key, value: value, written: written)), to: url)
    }

    private func write(_ data: Data, to url: URL) throws {
        try reader.willChange(url)
        try data.write(to: url, options: Self.writing)
    }

    /// The folder's files, remembering a folder that could not be listed.
    private func children(of folder: URL) -> [URL] {
        do {
            return try reader.list(folder).map { folder.appending(path: $0.lastPathComponent) }
        } catch {
            if !Self.isMissing(error) { state.unreadFolders.insert(folder.path) }
            return []
        }
    }

    private func list(_ folder: URL) -> [URL] {
        ((try? reader.list(folder)) ?? []).map { folder.appending(path: $0.lastPathComponent) }
    }

    private func removePhotos(in folder: URL, except draft: SavedDraft) {
        let kept = Set(draft.photos.map { photoURL($0.id, in: folder).lastPathComponent } + [Self.draftName])
        for file in list(folder) where !kept.contains(file.lastPathComponent) { try? remove(file) }
    }

    /// Deletes a file, or a folder starting with its `draft.json`.
    private func remove(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let files = list(url)
        for file in files.filter({ $0.lastPathComponent == Self.draftName }) + files.filter({ $0.lastPathComponent != Self.draftName }) {
            try remove(file)
        }
        try reader.willChange(url)
        try FileManager.default.removeItem(at: url)
    }

    private static func isMissing(_ error: any Error) -> Bool {
        [.fileReadNoSuchFile, .fileNoSuchFile].contains((error as? CocoaError)?.code)
    }

    /// When a draft or an answer was written. A folder's own date also changes with its photos.
    private static func modified(_ url: URL) -> Date {
        let date = { (path: String) in try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date }
        return date(url.appending(path: draftName).path) ?? date(url.path) ?? .distantPast
    }

    private static func size(_ url: URL) -> Int {
        let files = FileManager.default.subpaths(atPath: url.path)?.map { url.appending(path: $0) } ?? []
        return ([url] + files).reduce(0) { total, file in
            let values = try? file.resourceValues(forKeys: [.fileSizeKey])
            return total + (values?.fileSize ?? 0)
        }
    }

    private static func succeeds(_ work: () throws -> Void) -> Bool {
        do {
            try work()
            return true
        } catch {
            return false
        }
    }
}
