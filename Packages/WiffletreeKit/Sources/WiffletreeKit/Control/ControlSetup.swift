import Foundation

/// A status, with when it was asked for: its age counts from there, since the host may have
/// answered any time after.
public struct ControlAnswer: Equatable, Sendable {
    public let status: ControlStatus
    public let askedAt: ContinuousClock.Instant

    public init(status: ControlStatus, askedAt: ContinuousClock.Instant) {
        self.status = status
        self.askedAt = askedAt
    }
}

/// A request to let this device use Control with a new key, and what the phone may say of it. Ask
/// the host for its status every 2 seconds and tell it here.
public struct ControlSetup: Equatable, Sendable {
    /// What the phone may say of the request that waits at the host.
    public enum Vouch: Equatable, Sendable {
        /// The host has this device's key. Only now may the phone say so.
        case hasOurKey
        /// The host has another key: the human should decline there.
        case decline
        /// The request ended without this key being allowed.
        case ended
        /// This key is the one in force.
        case allowed
        /// The host has not said, or not lately enough.
        case unknown
    }

    /// How old a status may be to vouch: the contract's 4.5 s.
    public static let vouchesFor = Duration.milliseconds(4500)

    public let keyID: KeyID
    /// The scanned code was already used with another key.
    public let codeWasUsed: Bool
    private var latest: ControlAnswer?
    /// When the latest answer was asked for, or an asking failed.
    private var toldAt: ContinuousClock.Instant?

    /// - Parameter sentAt: When the request was sent: no status asked for before it vouches.
    public init(keyID: KeyID, codeWasUsed: Bool, sentAt: ContinuousClock.Instant) {
        self.keyID = keyID
        self.codeWasUsed = codeWasUsed
        toldAt = sentAt
    }

    /// The host answered. An answer to an earlier asking never takes a later one's place.
    public mutating func told(_ answer: ControlAnswer) {
        if let toldAt, answer.askedAt < toldAt { return }
        toldAt = answer.askedAt
        latest = answer
    }

    /// The asking failed or the connection dropped: what was said before vouches for nothing, nor
    /// does an answer still on its way.
    public mutating func failed(at now: ContinuousClock.Instant = .now) {
        toldAt = now
        latest = nil
    }

    /// What the phone may say now.
    public func vouch(at now: ContinuousClock.Instant = .now) -> Vouch {
        if codeWasUsed { return .decline }
        guard let latest, now - latest.askedAt <= Self.vouchesFor else { return .unknown }
        if latest.status.keyID == keyID { return .allowed }
        guard let pending = latest.status.pendingKeyID else { return .ended }
        return pending == keyID ? .hasOurKey : .decline
    }
}

/// How a recovery ended.
public enum ControlRecovery: Equatable, Sendable {
    /// The host has this key, the new one or that of an earlier try whose outcome was not heard. Tell
    /// the person to destroy the code.
    case recovered(KeyID)
    /// The host refused, in its words, and the key before stays in force.
    case refused(String)
    /// The host did not say which key it has, or may yet take the new one, so the new key is kept.
    /// It has recovered once a status names this key. Until then say nothing of the code.
    case unconfirmed(KeyID)
}

/// How a forgetting ended, when the host did not refuse it.
public enum ControlForgetting: Equatable, Sendable {
    /// The host has no key of this device's, and none is here.
    case forgotten
    /// The host has no key of this device's. One is kept here, such as one it may yet take.
    case forgottenOnHost
    /// The host did not say so, or still names a key that is here or one that waits, so every key is
    /// kept. The first status that names neither deletes them.
    case unconfirmed
}
