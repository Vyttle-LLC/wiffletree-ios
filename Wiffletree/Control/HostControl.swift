import Foundation
import Observation
import WiffletreeKit

/// What the screens ask of Face ID for Control on one host. `ControlAccess` is the real one.
protocol ControlService: Sendable {
    func status() async throws -> ControlAnswer
    func setUp(scanned: String) async throws -> ControlSetup
    func recover(typed: String) async throws -> ControlRecovery
    func forget(from tap: ControlTap) async throws -> ControlForgetting
}

extension ControlAccess: ControlService {}

/// The keys the screens need to know of: whether one is here, and whether iOS still gives it.
protocol ControlKeysHere: Sendable {
    var hasFaceID: Bool { get }
    func keys(for host: KeyID) throws -> [KeyID]
    func isUsable(_ key: KeyID, for host: KeyID) -> Bool
}

/// The warnings kept for a host, which only the person dismisses.
protocol SwitchWarnings: Sendable {
    func warnings(of host: KeyID) -> [SwitchWarning]
    func dismiss(_ warning: SwitchWarning, of host: KeyID)
}

/// What the Face ID screen of a host shows, from the host's latest status alone.
enum FaceIDPage: Equatable {
    /// The status failed, or none came: nothing is said of what is so (13e).
    case noAnswer
    /// No key of this iPhone's is in force (1 while not required, 13d while required).
    case notSetUp(required: Bool, canSetUp: Bool)
    /// The host has this iPhone's key, and iOS no longer gives it (13f).
    case keyLost(hasCode: Bool)
    /// The host set this iPhone to Not required (13c), with the key it may have too.
    case exempt(key: KeyID?, hasCode: Bool)
    /// This iPhone's key is in force (13, 13a, 13b, 13g).
    case setUp(required: Bool, hasCode: Bool, key: KeyID)

    init(_ answer: ControlAnswer?, keys: [KeyID], isUsable: (KeyID) -> Bool, hasFaceID: Bool) {
        guard let status = answer?.status else {
            self = .noAnswer
            return
        }
        switch status.standing {
        case .faceID:
            guard let key = status.keyID else {
                self = .noAnswer
                return
            }
            self = keys.contains(key) && isUsable(key)
                ? .setUp(required: status.required, hasCode: status.codeMade, key: key)
                : .keyLost(hasCode: status.codeMade)
        case .notRequired: self = .exempt(key: status.keyID, hasCode: status.codeMade)
        case .noKey: self = .notSetUp(required: status.required, canSetUp: status.available && hasFaceID)
        case .unknown: self = .noAnswer
        }
    }

    /// The line under "Face ID" in the host's Settings.
    func summary(host: String) -> String {
        switch self {
        case .noAnswer: "\(host) didn't answer about Face ID"
        case .notSetUp(let required, _): required ? "This iPhone only reads" : "Not set up"
        case .keyLost: "This iPhone's key no longer works"
        case .exempt: "Not required for this iPhone"
        case .setUp(let required, _, _): required ? "Required" : "Set up, not required"
        }
    }
}

/// Face ID for Control on one paired host, as its screens show it: the latest status, the
/// warnings, and the setup, recovery or forgetting under way.
@MainActor
@Observable
final class HostControl {
    let hostID: KeyID
    let hostName: String
    /// The latest status; nil once an asking failed, since an error vouches for nothing.
    private(set) var answer: ControlAnswer?
    private(set) var hasAsked = false
    private(set) var isAsking = false
    private(set) var warnings: [SwitchWarning] = []
    /// The key of a recovery whose outcome was not heard, once a status named it in force: the
    /// person is to be told to destroy the code. The key is kept over a relaunch until then.
    private(set) var recovered: KeyID?
    /// How the last forgetting ended, when it did not as asked.
    var forgetLine: FaceIDLine?
    private(set) var isForgetting = false
    /// A recovery's own sheet shows, which tells of its key itself.
    var recoveryShows = false
    /// How many times the connection dropped, for a screen that must stop vouching at once.
    private(set) var drops = 0
    /// What the Face ID screen shows. Read again with each status, never on a redraw: reading the
    /// keys asks the Keychain, and whether iOS still gives one asks Face ID.
    private(set) var page = FaceIDPage.noAnswer
    private var hasKeysHere = false

    @ObservationIgnored let service: any ControlService
    @ObservationIgnored private let keys: any ControlKeysHere
    @ObservationIgnored private let records: any SwitchWarnings
    @ObservationIgnored private let memory: RecoveryMemory

    init(hostID: KeyID, hostName: String, service: any ControlService, keys: any ControlKeysHere, records: any SwitchWarnings, memory: RecoveryMemory) {
        self.hostID = hostID
        self.hostName = hostName
        self.service = service
        self.keys = keys
        self.records = records
        self.memory = memory
        warnings = records.warnings(of: hostID)
        readKeys()
    }

    var hasFaceID: Bool { keys.hasFaceID }

    /// This iPhone's keys for the host. Asks the Keychain: never call it on a redraw.
    func keysHere() -> [KeyID] {
        (try? keys.keys(for: hostID)) ?? []
    }

    /// Whether the host's Settings show a Face ID section: only for a host that offers the check
    /// to a Control device, and that sets it up or has a key of this iPhone's.
    func isShown(offersCheck: Bool, level: AccessLevel) -> Bool {
        guard offersCheck, level == .control else { return false }
        if hasKeysHere { return true }
        guard let status = answer?.status else { return hasAsked }
        return status.available || status.standing != .noKey
    }

    /// Asks the host for its status.
    func refresh() async {
        isAsking = true
        defer { isAsking = false }
        do {
            let answer = try await service.status()
            self.answer = answer
            if let key = memory.key(of: hostID), answer.status.keyID == key { recovered = key }
        } catch {
            answer = nil
        }
        hasAsked = true
        readKeys()
        reloadWarnings()
    }

    /// iOS may have stopped giving a key meanwhile, as when Face ID was reset.
    func returnedToForeground() {
        readKeys()
    }

    /// Here the keys change only with a setup, recovery or forgetting, and each asks for a status after.
    private func readKeys() {
        let here = keysHere()
        hasKeysHere = !here.isEmpty
        page = FaceIDPage(answer, keys: here, isUsable: { [keys, hostID] in keys.isUsable($0, for: hostID) }, hasFaceID: keys.hasFaceID)
    }

    /// The connection dropped: what the host said no longer holds.
    func disconnected() {
        drops += 1
        answer = nil
        page = .noAnswer
        hasAsked = false
    }

    func reloadWarnings() {
        warnings = records.warnings(of: hostID)
    }

    func dismiss(_ warning: SwitchWarning) {
        records.dismiss(warning, of: hostID)
        reloadWarnings()
    }

    // MARK: - Recovery

    /// A recovery ended. The code is said to be spent only once the host has said which key it has.
    func recovery(ended outcome: ControlRecovery) {
        switch outcome {
        case .recovered(let key):
            // Told by the recovery's own screen while it shows, which takes it, and else by the host's.
            memory.setKey(nil, of: hostID)
            recovered = key
        case .unconfirmed(let key):
            memory.setKey(key, of: hostID)
        case .refused:
            break
        }
    }

    /// The recovery's own screen tells of a key a status named, and nothing else does.
    func takeRecovered() -> KeyID? {
        defer { destroyedCode() }
        return recovered
    }

    /// The person said they destroyed the code.
    func destroyedCode() {
        memory.setKey(nil, of: hostID)
        recovered = nil
    }

    // MARK: - Forgetting

    /// Forgets this iPhone's key at the host, for a tap. A line says how it ended unless as asked.
    func forget() async {
        guard !isForgetting else { return }
        isForgetting = true
        forgetLine = nil
        defer { isForgetting = false }
        do {
            let outcome = try await service.forget(from: ControlTap(reason: "Face ID to forget this key on \(hostName)"))
            if outcome == .unconfirmed {
                forgetLine = FaceIDLine(
                    title: "\(hostName)'s answer didn't come",
                    text: "It may have been forgotten. This iPhone keeps its key until it has asked.", action: .askNow, icon: .offline)
            }
        } catch {
            forgetLine = Self.forgetFailure(error, host: hostName)
        }
        await refresh()
    }

    /// Why a forgetting did not go: in the words every Face ID line uses, else the host's.
    static func forgetFailure(_ error: any Error, host: String) -> FaceIDLine {
        if let line = FaceIDLine(failure: error, ask: .forgetting, host: host) { return line }
        if let refusal = (error as? ConnectionError)?.refusal {
            return FaceIDLine(title: FaceIDAsk.forgetting.notDone, text: refusal, icon: .warning)
        }
        return FaceIDLine(title: FaceIDAsk.forgetting.notDone, text: FaceIDAsk.forgetting.kept ?? "", action: .tryFaceID)
    }
}

/// The key a recovery sent whose outcome was not heard, by host, over a relaunch. A key id is no secret.
struct RecoveryMemory {
    private let defaults: UserDefaults

    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func key(of host: KeyID) -> KeyID? {
        defaults.string(forKey: Self.key(host)).flatMap(KeyID.init(hex:))
    }

    func setKey(_ key: KeyID?, of host: KeyID) {
        defaults.set(key?.hex, forKey: Self.key(host))
    }

    private static func key(_ host: KeyID) -> String { "controlRecovery.\(host.hex)" }
}

/// Whether a change may have reached the host though no reply came. Only a `ConnectionError` can
/// say so: every other error, a cancelled or refused prompt among them, came before anything was sent.
func mayHaveArrived(_ error: any Error) -> Bool {
    (error as? ConnectionError)?.mayHaveArrived ?? false
}
