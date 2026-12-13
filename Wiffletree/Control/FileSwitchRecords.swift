import Foundation
import Synchronization
import WiffletreeKit

/// What this iPhone keeps of each host's switch, with the warnings it gave, in one file for each
/// host: in Application Support, out of backups, on this device only. Gone only with the host.
final class FileSwitchRecords: SwitchRecordStore {
    private struct Kept: Codable {
        var record: SwitchRecord
        var warnings: [SwitchWarning]
    }

    private let directory: URL
    private let lock = Mutex(())
    /// Told the host whose warnings changed.
    let changes: AsyncStream<KeyID>
    private let changed: AsyncStream<KeyID>.Continuation

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "ControlSwitch", directoryHint: .isDirectory)) {
        self.directory = directory
        (changes, changed) = AsyncStream.makeStream()
    }

    func record(of host: KeyID) throws -> SwitchRecord? {
        try lock.withLock { _ in try read(host)?.record }
    }

    func save(_ record: SwitchRecord, raising warnings: [SwitchWarning], of host: KeyID) throws {
        try lock.withLock { _ in
            var kept = try read(host) ?? Kept(record: record, warnings: [])
            kept.record = record
            for warning in warnings {
                kept.warnings.removeAll { $0.number == warning.number }
                kept.warnings.append(warning)
            }
            try write(kept, of: host)
        }
        if !warnings.isEmpty { changed.yield(host) }
    }

    /// The warnings the person has not dismissed, in the order they came.
    func warnings(of host: KeyID) -> [SwitchWarning] {
        lock.withLock { _ in (try? read(host))?.warnings ?? [] }
    }

    /// Takes a warning away on this iPhone only. What is kept of the switch stays as it is.
    func dismiss(_ warning: SwitchWarning, of host: KeyID) {
        lock.withLock { _ in
            guard var kept = try? read(host) else { return }
            kept.warnings.removeAll { $0 == warning }
            try? write(kept, of: host)
        }
        changed.yield(host)
    }

    /// The host was unpaired on this iPhone.
    func remove(_ host: KeyID) {
        lock.withLock { _ in try? FileManager.default.removeItem(at: file(host)) }
        changed.yield(host)
    }

    private func file(_ host: KeyID) -> URL {
        directory.appending(path: "\(host.hex).json")
    }

    /// Nil when there is none; throws when there is one that can't be read.
    private func read(_ host: KeyID) throws -> Kept? {
        let url = file(host)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        return try JSONDecoder().decode(Kept.self, from: Data(contentsOf: url))
    }

    private func write(_ kept: Kept, of host: KeyID) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try JSONEncoder().encode(kept).write(to: file(host), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

extension SwitchWarning {
    /// Which of the contract's three it is: a later one of the same number takes its place.
    var number: Int {
        switch self {
        case .off: 1
        case .olderOrDifferent: 2
        case .notOffered: 3
        }
    }
}
