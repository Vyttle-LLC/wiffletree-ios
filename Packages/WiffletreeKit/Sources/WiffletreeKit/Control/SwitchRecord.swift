import Foundation

/// What this device keeps of a host's "Require Face ID for Control", to notice that it changed.
/// Kept by the host's pinned key, on this device only.
public struct SwitchRecord: Codable, Equatable, Sendable {
    public internal(set) var required: Bool
    public internal(set) var number: UInt64
    public internal(set) var change: String?
    /// Whether warning 3 was said since the host last offered the check.
    public internal(set) var saidNotOffered = false
    /// When the answer came, Unix milliseconds by this device's clock: only for the warnings' words.
    public internal(set) var askedAt: Int64
}

/// A warning that a host's switch changed, for a person to notice. It stops nothing. Each carries
/// when this device last asked before it, Unix milliseconds.
public enum SwitchWarning: Codable, Equatable, Sendable {
    /// 1: it was on, and is off.
    case off(wasOnAt: Int64)
    /// 2: it is older than, or different from, the one this device saw.
    case olderOrDifferent(seenAt: Int64)
    /// 3: it was on, and the host does not offer Face ID for Control now.
    case notOffered(wasOnAt: Int64)
}

/// Where the records are kept, and the warnings until the person dismisses them.
public protocol SwitchRecordStore: Sendable {
    /// Nil when there is none. Throws when it can't be read, so it is never taken for the first answer.
    func record(of host: KeyID) throws -> SwitchRecord?
    /// Keeps the record and what it gave at once, so neither is lost without the other. A later
    /// warning of the same number takes the earlier one's place.
    func save(_ record: SwitchRecord, raising warnings: [SwitchWarning], of host: KeyID) throws
}

extension SwitchRecord {
    /// What to keep of a host's switch from now on, and what to warn of.
    ///
    /// - Parameters:
    ///   - answer: What the host answered on this connection; nil for an error or no answer.
    ///   - level: What the host's sign-in said this device may do.
    ///   - offersCheck: Whether `welcome` has `control-check`.
    ///   - now: Unix milliseconds.
    static func judged(
        _ kept: SwitchRecord?, answer: ControlStatus?, level: AccessLevel, offersCheck: Bool, at now: Int64
    ) -> (kept: SwitchRecord?, warnings: [SwitchWarning]) {
        guard level == .control else { return (kept, []) }
        guard offersCheck else { return notOffered(kept) }
        guard let answer else {
            var kept = kept
            kept?.saidNotOffered = false
            return (kept, [])
        }
        let new = SwitchRecord(required: answer.required, number: answer.switchNumber, change: answer.switchChange, askedAt: now)
        guard let kept else { return (new, []) }
        var warnings: [SwitchWarning] = []
        if kept.required, !new.required { warnings.append(.off(wasOnAt: kept.askedAt)) }
        if new.number < kept.number || (new.number == kept.number && new.change != kept.change) {
            warnings.append(.olderOrDifferent(seenAt: kept.askedAt))
        }
        return (new, warnings)
    }

    private static func notOffered(_ kept: SwitchRecord?) -> (kept: SwitchRecord?, warnings: [SwitchWarning]) {
        guard var kept, kept.required, !kept.saidNotOffered else { return (kept, []) }
        kept.saidNotOffered = true
        return (kept, [.notOffered(wasOnAt: kept.askedAt)])
    }
}
