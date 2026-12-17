import Foundation
import Synchronization
import Testing
import WiffletreeKit
@testable import Wiffletree

// MARK: - Doubles

/// A host's Face ID for Control as a test says it is.
final class FakeControlService: ControlService {
    struct State {
        var status: Result<ControlStatus, ConnectionError>?
        var setUp: Result<ControlSetup, any Error>?
        var recovery: Result<ControlRecovery, any Error>?
        var forgetting: Result<ControlForgetting, any Error>?
        /// `setUp` waits until cancelled.
        var setUpHangs = false
        var setUpCancelled = false
        /// Done as `setUp` runs, as the Kit makes the key before it sends.
        var whileSettingUp: (@Sendable () -> Void)?
        var statusAsked = 0
        /// `recover` answers only once this ends, whatever cancels it.
        var recoverGate: AsyncStream<Void>?
        var recoverStarted = false
    }

    let state = Mutex(State())

    func change(_ change: (inout State) -> Void) { state.withLock { change(&$0) } }

    func status() async throws -> ControlAnswer {
        let result = state.withLock { state in
            state.statusAsked += 1
            return state.status
        }
        guard let result else { throw ConnectionError.notConnected }
        return ControlAnswer(status: try result.get(), askedAt: .now)
    }

    func setUp(scanned: String) async throws -> ControlSetup {
        if state.withLock({ $0.setUpHangs }) {
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                state.withLock { $0.setUpCancelled = true }
                throw CancellationError()
            }
        }
        state.withLock { $0.whileSettingUp }?()
        guard let result = state.withLock({ $0.setUp }) else { throw ConnectionError.notConnected }
        return try result.get()
    }

    func recover(typed: String) async throws -> ControlRecovery {
        if let gate = state.withLock({ state -> AsyncStream<Void>? in
            state.recoverStarted = true
            return state.recoverGate
        }) {
            // As the Kit's request does: its answer comes whether its asker has gone or not.
            await Task { for await _ in gate {} }.value
        }
        guard let result = state.withLock({ $0.recovery }) else { throw ConnectionError.notConnected }
        return try result.get()
    }

    func forget(from tap: ControlTap) async throws -> ControlForgetting {
        guard let result = state.withLock({ $0.forgetting }) else { throw ConnectionError.notConnected }
        return try result.get()
    }
}

final class FakeKeysHere: ControlKeysHere {
    let state = Mutex<(keys: [KeyID], lost: Set<KeyID>, hasFaceID: Bool)>(([], [], true))
    /// How many times the keys were read, each of which asks the Keychain in the app.
    let reads = Mutex(0)

    var hasFaceID: Bool { state.withLock { $0.hasFaceID } }

    func keys(for host: KeyID) throws -> [KeyID] {
        reads.withLock { $0 += 1 }
        return state.withLock { $0.keys }
    }

    func isUsable(_ key: KeyID, for host: KeyID) -> Bool {
        reads.withLock { $0 += 1 }
        return state.withLock { !$0.lost.contains(key) }
    }
}

final class FakeWarnings: SwitchWarnings {
    let kept = Mutex<[SwitchWarning]>([])
    func warnings(of host: KeyID) -> [SwitchWarning] { kept.withLock { $0 } }
    func dismiss(_ warning: SwitchWarning, of host: KeyID) { kept.withLock { $0.removeAll { $0 == warning } } }
}

/// A status as a host says it.
func faceIDStatus(
    required: Bool = true, standing: String = "face_id", key: KeyID? = nil, pending: KeyID? = nil, endsInMs: Int? = nil,
    codeMade: Bool = true, available: Bool = true
) throws -> ControlStatus {
    var json: [String: Any] = [
        "required": required, "switch_number": 3, "switch_change": String(repeating: "ab", count: 16), "available": available,
        "standing": standing, "code_made": codeMade,
    ]
    if let key { json["key_id"] = key.hex }
    if let pending { json["pending_key_id"] = pending.hex }
    if let endsInMs { json["ends_in_ms"] = endsInMs }
    let data = try JSONSerialization.data(withJSONObject: json)
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return try decoder.decode(ControlStatus.self, from: data)
}

@MainActor
private struct Bench {
    let service = FakeControlService()
    let keys = FakeKeysHere()
    let warnings = FakeWarnings()
    let defaults = UserDefaults(suiteName: "FaceIDTests.\(UUID().uuidString)")!
    let hostID = DeviceKey().id
    let key = DeviceKey().id

    func control() -> HostControl {
        HostControl(
            hostID: hostID, hostName: "Studio Mac", service: service, keys: keys, records: warnings, memory: RecoveryMemory(defaults))
    }

    func answering(_ status: ControlStatus) {
        service.change { $0.status = .success(status) }
    }

    func keyHere() {
        keys.state.withLock { $0.keys = [key] }
    }
}

@MainActor
private func eventually(tries: Int = 300, _ condition: () -> Bool) async throws {
    for _ in 0..<tries where !condition() {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(condition())
}

// MARK: - The Face ID screen

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct FaceIDPageTests {
    private let bench = Bench()

    private func page(_ status: ControlStatus?) async -> FaceIDPage {
        if let status { bench.answering(status) } else { bench.service.change { $0.status = .failure(.timedOut) } }
        let control = bench.control()
        await control.refresh()
        return control.page
    }

    @Test func eachStatusHasItsPage() async throws {
        let key = bench.key
        bench.keyHere()
        #expect(await page(try faceIDStatus(required: true, key: key)) == .setUp(required: true, hasCode: true, key: key))
        #expect(await page(try faceIDStatus(required: false, key: key)) == .setUp(required: false, hasCode: true, key: key))
        #expect(await page(try faceIDStatus(required: true, key: key, codeMade: false)) == .setUp(required: true, hasCode: false, key: key))
        #expect(await page(try faceIDStatus(required: true, standing: "no_key", codeMade: false)) == .notSetUp(required: true, canSetUp: true))
        #expect(await page(try faceIDStatus(required: false, standing: "no_key", available: false)) == .notSetUp(required: false, canSetUp: false))
        #expect(await page(try faceIDStatus(standing: "not_required")) == .exempt(key: nil, hasCode: true))
        #expect(await page(try faceIDStatus(standing: "something_new")) == .noAnswer)
        #expect(await page(nil) == .noAnswer)
    }

    /// 13f: the host has a key that is not here, or one iOS no longer gives.
    @Test func aKeyIOSNoLongerGivesIsLost() async throws {
        let key = bench.key
        #expect(await page(try faceIDStatus(key: key)) == .keyLost(hasCode: true))
        bench.keyHere()
        bench.keys.state.withLock { $0.lost = [key] }
        #expect(await page(try faceIDStatus(key: key, codeMade: false)) == .keyLost(hasCode: false))
    }

    /// "Face ID protects this" is said only of `required` with `face_id`.
    @Test func onlyRequiredWithAKeyInForceIsProtected() async throws {
        bench.keyHere()
        let cases: [(ControlStatus, Bool)] = [
            (try faceIDStatus(required: true, key: bench.key), true),
            (try faceIDStatus(required: false, key: bench.key), false),
            (try faceIDStatus(required: true, standing: "no_key"), false),
            (try faceIDStatus(required: true, standing: "not_required"), false),
        ]
        for (status, protects) in cases {
            let isProtected = if case .setUp(required: true, _, _) = await page(status) { true } else { false }
            #expect(isProtected == protects)
        }
    }

    @Test func theSectionShowsOnlyForAControlDeviceOfAHostThatOffersIt() async throws {
        bench.answering(try faceIDStatus(required: false, standing: "no_key", available: false))
        let control = bench.control()
        await control.refresh()
        #expect(!control.isShown(offersCheck: false, level: .control))
        #expect(!control.isShown(offersCheck: true, level: .viewOnly))
        // A version that can't set up, and no key: nothing.
        #expect(!control.isShown(offersCheck: true, level: .control))
        bench.keyHere()
        await control.refresh()
        #expect(control.isShown(offersCheck: true, level: .control))
    }

    /// A redraw reads the page and the section again; neither asks the Keychain or Face ID.
    @Test func aRedrawReadsNoKeys() async throws {
        bench.keyHere()
        bench.answering(try faceIDStatus(key: bench.key))
        let control = bench.control()
        await control.refresh()
        let reads = bench.keys.reads.withLock { $0 }
        for _ in 0..<5 {
            #expect(control.page == .setUp(required: true, hasCode: true, key: bench.key))
            #expect(control.isShown(offersCheck: true, level: .control))
        }
        #expect(bench.keys.reads.withLock { $0 } == reads)
        await control.refresh()
        #expect(bench.keys.reads.withLock { $0 } > reads)
    }

    /// Face ID was reset while the app was away, over a connection that stayed: shown on return.
    @Test func aKeyLostWhileAwayShowsOnReturn() async throws {
        bench.keyHere()
        bench.answering(try faceIDStatus(key: bench.key))
        let control = bench.control()
        await control.refresh()
        #expect(control.page == .setUp(required: true, hasCode: true, key: bench.key))
        bench.keys.state.withLock { $0.lost = [bench.key] }
        control.returnedToForeground()
        #expect(control.page == .keyLost(hasCode: true))
    }

    @Test func anErrorVouchesForNothing() async throws {
        bench.keyHere()
        bench.answering(try faceIDStatus(key: bench.key))
        let control = bench.control()
        await control.refresh()
        #expect(control.page != .noAnswer)
        bench.service.change { $0.status = .failure(.timedOut) }
        await control.refresh()
        #expect(control.page == .noAnswer)
        #expect(control.page.summary(host: "Studio Mac") == "Studio Mac didn't answer about Face ID")
    }

    @Test func asksAgainSaysWhatIsLeftOfThisConnectionsCheck() {
        let asked = ContinuousClock.now
        #expect(FaceIDWords.asksAgain(endsIn: .seconds(170), askedAt: asked, now: asked + .seconds(10)) == "in 3 min")
        #expect(FaceIDWords.asksAgain(endsIn: .seconds(30), askedAt: asked, now: asked + .seconds(31)) == "at the next change")
        #expect(FaceIDWords.asksAgain(endsIn: nil, askedAt: asked, now: asked) == "at the next change")
    }
}

// MARK: - Forget, recovery and warnings

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct FaceIDChangeTests {
    private let bench = Bench()

    @Test func aForgettingThatWasNotHeardSaysSoAndKeepsTheKey() async throws {
        bench.service.change { $0.forgetting = .success(.unconfirmed) }
        let control = bench.control()
        await control.forget()
        #expect(control.forgetLine?.title == "Studio Mac's answer didn't come")
        #expect(control.forgetLine?.text == "It may have been forgotten. This iPhone keeps its key until it has asked.")
        #expect(control.forgetLine?.action == .askNow)
    }

    @Test func aCancelledForgettingIsNotForgotten() async throws {
        bench.service.change { $0.forgetting = .failure(ControlKeyError.cancelled) }
        let control = bench.control()
        await control.forget()
        #expect(control.forgetLine == FaceIDLine(title: "Not forgotten", text: "The key is as it was.", action: .tryFaceID))
        bench.service.change { $0.forgetting = .success(.forgotten) }
        await control.forget()
        #expect(control.forgetLine == nil)
    }

    /// An unconfirmed recovery is remembered over a relaunch, and told only once a status names its key.
    @Test func anUnconfirmedRecoveryIsToldOnceAStatusNamesItsKey() async throws {
        let key = bench.key
        bench.answering(try faceIDStatus(key: DeviceKey().id))
        bench.control().recovery(ended: .unconfirmed(key))
        let relaunched = bench.control()
        await relaunched.refresh()
        #expect(relaunched.recovered == nil)
        bench.answering(try faceIDStatus(key: key, codeMade: false))
        await relaunched.refresh()
        #expect(relaunched.recovered == key)
        relaunched.destroyedCode()
        #expect(relaunched.recovered == nil)
        await bench.control().refresh()
        #expect(bench.control().recovered == nil)
    }

    /// Its sheet went while the request was out, and the host recovered: the person is still told.
    @Test func aRecoveryAnsweredAfterItsSheetWentIsStillTold() async throws {
        let key = bench.key
        let (gate, open) = AsyncStream<Void>.makeStream()
        bench.service.change {
            $0.recoverGate = gate
            $0.recovery = .success(.recovered(key))
        }
        let control = bench.control()
        let flow = RecoveryFlow(control: control)
        flow.continue(with: "TMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-YR")
        try await eventually { bench.service.state.withLock { $0.recoverStarted } }
        flow.end()
        open.finish()
        try await eventually { control.recovered == key }
        #expect(flow.step == .working)
    }

    /// The same with an unheard answer: the key's id is remembered.
    @Test func anUnheardRecoveryAfterItsSheetWentIsRemembered() async throws {
        let key = bench.key
        let (gate, open) = AsyncStream<Void>.makeStream()
        bench.service.change {
            $0.recoverGate = gate
            $0.recovery = .success(.unconfirmed(key))
        }
        let flow = RecoveryFlow(control: bench.control())
        flow.continue(with: "TMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-YR")
        try await eventually { bench.service.state.withLock { $0.recoverStarted } }
        flow.end()
        open.finish()
        try await eventually { RecoveryMemory(bench.defaults).key(of: bench.hostID) == key }
    }

    /// While its own screen shows, the screen takes it, and the host's screen shows nothing more.
    @Test func aRecoveryWhoseSheetShowsIsToldThere() async throws {
        let key = bench.key
        bench.service.change { $0.recovery = .success(.recovered(key)) }
        let control = bench.control()
        let flow = RecoveryFlow(control: control)
        flow.continue(with: "TMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-YR")
        try await eventually { flow.step == .recovered }
        #expect(control.recovered == nil)
    }

    /// Its answer unheard, its own sheet still up: a status asked for anywhere that names the key
    /// tells it there, and not on the host's screen too.
    @Test func anUnheardRecoveryIsToldOnItsOwnSheetOnceAStatusNamesItsKey() async throws {
        let key = bench.key
        bench.service.change { $0.recovery = .success(.unconfirmed(key)) }
        let control = bench.control()
        let flow = RecoveryFlow(control: control)
        flow.continue(with: "TMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-YR")
        try await eventually { flow.step == .unconfirmed(key) }
        #expect(control.recoveryShows)
        bench.answering(try faceIDStatus(key: key, codeMade: false))
        await control.refresh()
        try await eventually { flow.step == .recovered }
        #expect(control.recovered == nil)
        flow.end()
        #expect(!control.recoveryShows)
    }

    /// A status named the key before the unheard answer came: the sheet tells it at once.
    @Test func aKeyNamedBeforeTheWatchStartsIsToldAtOnce() async throws {
        let key = bench.key
        let (gate, open) = AsyncStream<Void>.makeStream()
        bench.service.change {
            $0.recoverGate = gate
            $0.recovery = .success(.unconfirmed(key))
        }
        let control = bench.control()
        let flow = RecoveryFlow(control: control)
        flow.continue(with: "TMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-YR")
        try await eventually { bench.service.state.withLock { $0.recoverStarted } }
        RecoveryMemory(bench.defaults).setKey(key, of: bench.hostID)
        bench.answering(try faceIDStatus(key: key, codeMade: false))
        await control.refresh()
        #expect(control.recovered == key)
        open.finish()
        try await eventually { flow.step == .recovered }
        #expect(control.recovered == nil)
    }

    /// The same words as every other Face ID line, from one place.
    @Test func aForgettingThatDidNotGoSaysWhy() {
        func line(_ error: any Error) -> FaceIDLine { HostControl.forgetFailure(error, host: "Studio Mac") }
        let errors: [any Error] = [
            ControlError.keyChangeRunning, ControlKeyError.notKept, ControlKeyError.unreadable, ControlKeyError.lost,
            ControlKeyError.faceIDUnavailable, ControlKeyError.lockedOut, ControlKeyError.interrupted, ControlKeyError.cancelled,
        ]
        for error in errors {
            #expect(line(error) == FaceIDLine(failure: error, ask: .forgetting, host: "Studio Mac"))
        }
        #expect(line(ControlError.keyChangeRunning).action == nil)
        #expect(line(ControlKeyError.faceIDUnavailable).action == .settings)
        #expect(line(ControlKeyError.lockedOut).title == "Face ID is locked")
        #expect(line(ControlKeyError.cancelled) == FaceIDLine(title: "Not forgotten", text: "The key is as it was.", action: .tryFaceID))
        #expect(line(ConnectionError.commandFailed("No")) == FaceIDLine(title: "Not forgotten", text: "No", icon: .warning))
        // 13f's own sentence: nothing is said to be kept of a key iOS no longer gives.
        #expect(line(ControlKeyError.lost) == FaceIDLine(title: "This iPhone's key no longer works", text: FaceIDWords.keyLost, icon: .warning))
    }

    /// Settings opens iOS Settings and Set up opens setup: only a retry asks to forget again.
    @Test func aForgettingLinesButtonsDoWhatTheySay() {
        func step(_ error: any Error) -> FaceIDLine.Action.ForgetStep? {
            HostControl.forgetFailure(error, host: "Studio Mac").action?.forgetStep
        }
        #expect(step(ControlKeyError.faceIDUnavailable) == .settings)
        #expect(step(ConnectionError.refused("Set it up on Studio Mac", .faceIDNotSetUp)) == .setUp)
        #expect(step(ControlKeyError.cancelled) == .forgetAgain)
        #expect(FaceIDLine.Action.askNow.forgetStep == .askAgain)
    }

    @Test func recoveryLinesSayWhatTheHostSaid() {
        #expect(RecoveryFlow.failure(ControlError.notARecoveryCode).text == "A recovery code has 26 letters and numbers, and none is a U.")
        #expect(RecoveryFlow.failure(ControlKeyError.notMatched).text == "Your face wasn't recognised. The code was not sent.")
        #expect(RecoveryFlow.refusal("That recovery code doesn't work").text
            == "Check what you typed. If it was used, or the key was forgotten, set Face ID up again on the Mac.")
        #expect(RecoveryFlow.refusal("Use a new key for Face ID for Control").text == "Use a new key for Face ID for Control. This didn't use the code.")
        #expect(RecoveryFlow.refusal("The store could not be read").title == "It didn't work")
    }

    /// Face ID turned off for Wiffletree: setup's words and its way to iOS Settings, not a retry that can't work.
    @Test func aRecoveryWithoutFaceIDSendsToSettings() {
        let line = RecoveryFlow.failure(ControlKeyError.faceIDUnavailable)
        #expect(line.text == "Wiffletree may not use Face ID. Turn it on in iOS Settings.")
        #expect(line.action == .settings)
    }

    /// Last bits no code has: told as a wrong code is, not as a code of the wrong length.
    @Test func wrongLastBitsAreAWrongCode() {
        #expect(RecoveryFlow.failure(ControlError.wrongRecoveryCode) == RecoveryFlow.refusal("That recovery code doesn't work"))
    }

    @Test func onlyANotSavedNoteIsSaidToBeTakenBack() throws {
        func notes(_ kinds: [String]) throws -> [ControlNote] {
            try kinds.map {
                let json = #"{"id": "\#($0)", "kind": "\#($0)", "device_name": "Old iPhone", "short_id": "2e90d7a5", "at": 1}"#
                return try HostJSONForTests.controlDecoder.decode(ControlNote.self, from: Data(json.utf8))
            }
        }
        #expect(ControlNotesSection(notes: try notes(["recovered", "switch_lost"]), hostName: "Studio Mac").footer
            == "Only Studio Mac can dismiss these.")
        #expect(ControlNotesSection(notes: try notes(["recovered", "not_saved"]), hostName: "Studio Mac").footer
            == "Only Studio Mac can dismiss these. Saving that change later takes its \"not saved\" note away.")
    }

    @Test func aLostAnswerToTheCodeKeepsAskingUntilTheHostSaysWhichKey() async throws {
        let key = bench.key
        bench.service.change { $0.recovery = .success(.unconfirmed(key)) }
        let flow = RecoveryFlow(control: bench.control())
        flow.continue(with: "TMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-YR")
        try await eventually { flow.step == .unconfirmed(key) }
        // The key before it: the code was not spent.
        bench.answering(try faceIDStatus(key: DeviceKey().id))
        await flow.askNow()
        #expect(flow.step == .typing)
        bench.service.change { $0.recovery = .success(.unconfirmed(key)) }
        flow.continue(with: "TMTP-N2N9-FJVY-0BMF-XDKP-ME9Y-YR")
        try await eventually { flow.step == .unconfirmed(key) }
        bench.answering(try faceIDStatus(key: key, codeMade: false))
        await flow.askNow()
        #expect(flow.step == .recovered)
    }

    @Test func dismissingAWarningTakesOnlyThatOne() {
        bench.warnings.kept.withLock { $0 = [.off(wasOnAt: 1), .olderOrDifferent(seenAt: 1)] }
        let control = bench.control()
        control.dismiss(.off(wasOnAt: 1))
        #expect(control.warnings == [.olderOrDifferent(seenAt: 1)])
    }
}

// MARK: - Setting up

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct FaceIDSetupTests {
    private let bench = Bench()

    private func waiting(_ setup: ControlSetup) async throws -> FaceIDSetupFlow {
        bench.service.change { $0.setUp = .success(setup) }
        let flow = FaceIDSetupFlow(control: bench.control())
        flow.scan()
        flow.scanned("{}")
        try await eventually { flow.step == .waiting }
        return flow
    }

    @Test func theHostHasThisKeyOnlyWhileItsLatestAnswerSaysSo() async throws {
        let key = bench.key
        bench.answering(try faceIDStatus(standing: "no_key", pending: key))
        let flow = try await waiting(ControlSetup(keyID: key, codeWasUsed: false, sentAt: .now - .seconds(1)))
        try await eventually { flow.vouch == .hasOurKey }
        bench.answering(try faceIDStatus(standing: "no_key", pending: DeviceKey().id))
        try await eventually { flow.vouch == .decline }
        bench.answering(try faceIDStatus(standing: "no_key"))
        try await eventually { flow.vouch == .ended }
        bench.keyHere()
        bench.answering(try faceIDStatus(required: false, key: key, codeMade: false))
        try await eventually { flow.step == .allowed(required: false, key: key) }
        flow.end()
    }

    @Test func aDropVouchesForNothingAtOnce() async throws {
        let key = bench.key
        bench.answering(try faceIDStatus(standing: "no_key", pending: key))
        let flow = try await waiting(ControlSetup(keyID: key, codeWasUsed: false, sentAt: .now - .seconds(1)))
        try await eventually { flow.vouch == .hasOurKey }
        bench.service.change { $0.status = nil }
        flow.control.disconnected()
        try await eventually { flow.vouch == .unknown }
        flow.end()
    }

    @Test func aCodeUsedWithAnotherKeySaysToDecline() async throws {
        let flow = try await waiting(ControlSetup(keyID: bench.key, codeWasUsed: true, sentAt: .now))
        try await eventually { flow.vouch == .decline }
        #expect(flow.setup?.codeWasUsed == true)
        flow.end()
    }

    /// The reply was lost and the key kept: no button while the host doesn't answer, Scan once it
    /// does, and set up if it allows the key later.
    @Test(arguments: [ConnectionError.closed, .timedOut])
    func aLostReplyKeepsWatching(_ error: ConnectionError) async throws {
        let key = bench.key
        let keys = bench.keys
        bench.service.change {
            $0.setUp = .failure(error)
            $0.whileSettingUp = { keys.state.withLock { $0.keys = [key] } }
        }
        let flow = FaceIDSetupFlow(control: bench.control())
        flow.scan()
        flow.scanned("{}")
        let closed = FaceIDLine(title: "Not set up", text: "The connection closed", icon: .offline)
        try await eventually { flow.step == .waiting && flow.lostLine == closed }
        bench.answering(try faceIDStatus(standing: "no_key"))
        try await eventually(tries: 1000) { flow.lostLine?.action == .scan }
        bench.answering(try faceIDStatus(key: key))
        try await eventually(tries: 1000) { flow.step == .allowed(required: true, key: key) }
        flow.end()
    }

    /// The sheet goes while the key is made: its task is cancelled, and nothing is sent.
    @Test func closingTheSheetCancelsTheSetup() async throws {
        bench.service.change { $0.setUpHangs = true }
        let flow = FaceIDSetupFlow(control: bench.control())
        flow.scan()
        flow.scanned("{}")
        #expect(flow.step == .working)
        flow.end()
        try await eventually { bench.service.state.withLock { $0.setUpCancelled } }
    }

    @Test func eachWayTheScanFailsHasItsWords() {
        func text(_ error: any Error, _ scanned: String = "{}") -> String {
            FaceIDSetupFlow.failure(error, scanned: scanned, host: "Studio Mac").text
        }
        #expect(text(ControlError.setupCodeForAnotherDevice)
            == "This code isn't for this iPhone on Studio Mac. Choose Set up Face ID on this iPhone's row there.")
        #expect(text(ControlError.notASetupCode, #"{"terminal_secret":"x"}"#)
            == "This is Terminal's code. Choose Set up Face ID on this iPhone's row on Studio Mac.")
        #expect(text(ControlKeyError.notMatched) == "Your face wasn't recognised, so Studio Mac was told nothing.")
        #expect(text(ConnectionError.commandFailed("That code no longer works. Show a new one on Studio Mac"))
            == "That code no longer works. Show a new one on Studio Mac")
        #expect(FaceIDSetupFlow.failure(ConnectionError.commandFailed("Use a new key for Face ID for Control"), scanned: "", host: "S").action
            == .makeNewKey)
        #expect(text(ConnectionError.closed) == "The connection closed")
        #expect(FaceIDSetupFlow.failure(ControlError.keyChangeRunning, scanned: "", host: "S").action == nil)
    }
}

// MARK: - A tap that was not done

@MainActor
@Suite
struct FaceIDLineTests {
    private func line(_ error: any Error, _ ask: FaceIDAsk = .message) -> FaceIDLine? {
        FaceIDLine(failure: error, ask: ask, host: "Studio Mac")
    }

    @Test func eachWayThePromptFailsHasItsWords() {
        #expect(line(ControlKeyError.interrupted)?.text == "Face ID was interrupted. Your message is kept.")
        #expect(line(ControlKeyError.faceIDUnavailable)?.text == "Wiffletree may not use Face ID. Turn it on in iOS Settings. Your message is kept.")
        #expect(line(ControlKeyError.cancelled) == FaceIDLine(title: "Not sent", text: "Your message is kept.", action: .tryFaceID))
        #expect(line(CancellationError())?.title == "Not sent")
        #expect(line(ControlKeyError.lockedOut)?.title == "Face ID is locked")
        let needed = ConnectionError.refused("Face ID is needed for this on Studio Mac", .faceIDNeeded)
        #expect(line(needed)?.text == "Face ID is needed for this on Studio Mac. Your message is kept.")
        let notSetUp = ConnectionError.refused(
            "Studio Mac needs Face ID for this, and this device isn't set up for it. Set it up on Studio Mac", .faceIDNotSetUp)
        #expect(line(notSetUp) == FaceIDLine(
            title: "Not sent", text: "Studio Mac needs Face ID for this, and this device isn't set up for it. Set it up on Studio Mac",
            action: .setUp, icon: .eye))
        #expect(line(ConnectionError.refused("Face ID is needed for this on Studio Mac", .faceIDNeeded), .answer(hasWords: true))?.title
            == "Not answered")
    }

    @Test func otherFailuresKeepTheirOwnWords() {
        #expect(line(ConnectionError.notConnected) == nil)
        #expect(line(ConnectionError.commandFailed("View only: Studio Mac refuses changes from this device")) == nil)
    }

    /// Only a `ConnectionError` can say a change may have arrived: a prompt that ended sent nothing.
    @Test func whatEndedBeforeSendingNeverMayHaveArrived() {
        #expect(!mayHaveArrived(CancellationError()))
        #expect(!mayHaveArrived(ControlKeyError.cancelled))
        #expect(!mayHaveArrived(ControlError.keyNotHere))
        #expect(!mayHaveArrived(ControlError.keyChangeRunning))
        #expect(!mayHaveArrived(ConnectionError.refused("No", .faceIDNeeded)))
        #expect(mayHaveArrived(ConnectionError.timedOut))
    }

    @Test func theWarningsAreTheContractsWords() {
        let at: Int64 = 1_796_000_000_000
        let time = FaceIDWords.dateAndTime(at)
        #expect(FaceIDWords.warning(.off(wasOnAt: at), host: "Studio Mac")
            == "Face ID for Control is off on Studio Mac. It was on when this iPhone last asked, \(time). If you didn't expect this, look in Remote access on Studio Mac.")
        #expect(FaceIDWords.warning(.notOffered(wasOnAt: at), host: "Office mini")
            == "Office mini doesn't offer Face ID for Control now. It was on when this iPhone last asked, \(time). An older version of Wiffletree does this too.")
    }
}

// MARK: - Wiring

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct FaceIDWiringTests {
    private func pairedHost(_ connection: FakeConnection, capabilities: Set<String>) async throws -> LiveHost {
        let studio = PairedHost.fake("Studio Mac")
        let host = LiveHost(id: .paired(studio.id), paired: studio, lastSeen: nil, connect: { connection })
        connection.yield(.connected(address: HostAddress(host: "studio.local"), level: .control, capabilities: capabilities))
        try await eventually { host.snapshot != nil }
        return host
    }

    /// One tap for the message, with what it is for; a cancelled prompt leaves it not sent.
    @Test func aSendIsOneTapAndACancelledPromptIsNotSent() async throws {
        let connection = FakeConnection()
        let host = try await pairedHost(connection, capabilities: ["control-check"])
        let chat = ProjectChat(host: host, projectID: "p")
        connection.fail(with: ControlKeyError.cancelled)
        chat.draft = "Ship it"
        await chat.send()
        #expect(connection.tapReasons == ["Face ID to send to Tide alerts"])
        #expect(chat.faceIDFailure == FaceIDLine(title: "Not sent", text: "Your message is kept.", action: .tryFaceID))
        #expect(chat.draft == "Ship it")
    }

    /// K1's F8: an Inbox answer whose prompt was cancelled did not arrive.
    @Test func aCancelledPromptInTheInboxDidNotArrive() async throws {
        let connection = FakeConnection(snapshot: .with(open: 1))
        let host = try await pairedHost(connection, capabilities: ["control-check"])
        let model = InboxModel(host: host)
        let item = try #require(model.open.first)
        connection.fail(with: CancellationError())
        await model.answer(item, with: "Yes")
        #expect(connection.tapReasons == ["Face ID to answer on Studio Mac"])
        #expect(model.lines[item.id]?.title == "Not answered")
        // Not one that may have arrived: once it leaves the Inbox it was answered on the Mac.
        connection.set(.with(open: 0))
        host.refresh()
        try await eventually { model.history.first?.id == item.id }
        #expect(model.history.first?.outcome == .elsewhere)
    }

    /// A lost answer to an approval says what was asked: approved or denied.
    @Test(arguments: [true, false])
    func aLostApprovalSaysWhatWasAsked(approves: Bool) async throws {
        let json = #"{"projects": [{"id": "p", "name": "Tide alerts"}], "sessions": [{"id": "s", "projectId": "p", "name": "Tide alerts", "role": "project_orchestrator", "provider": "claude", "status": "ready"}], "attention": [{"id": "a", "projectId": "p", "sessionId": "s", "operationId": "permission:1", "prompt": "Run it?", "approval": {"permission": {}}}]}"#
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(json.utf8))
        let connection = FakeConnection(snapshot: snapshot)
        let host = try await pairedHost(connection, capabilities: ["control-check"])
        let model = InboxModel(host: host)
        let item = try #require(model.open.first)
        try #require(!item.isQuestion)
        connection.failure = .timedOut
        if approves { await model.approve(item) } else { await model.deny(item) }
        #expect(connection.tapReasons == ["Face ID to \(approves ? "approve" : "deny") on Studio Mac"])
        #expect(model.lines[item.id]?.text
            == "It may have been \(approves ? "approved" : "denied"). Reading the item again before you decide.")
    }

    /// A failed dismissal's "Try Face ID" dismisses again, and never sends an earlier unsent answer.
    @Test func tryingAFailedDismissalAgainDismisses() async throws {
        let connection = FakeConnection(snapshot: .with(open: 1))
        let host = try await pairedHost(connection, capabilities: ["control-check"])
        let model = InboxModel(host: host)
        let item = try #require(model.open.first)
        connection.fail(with: ControlKeyError.cancelled)
        await model.answer(item, with: "Yes")
        await model.dismiss(item)
        #expect(model.lines[item.id]?.title == "Not dismissed")
        await model.retry(item)
        let types = connection.requested.map { $0.prefix { $0 != " " } }
        #expect(types == ["resolve_attention", "dismiss_attention", "dismiss_attention"])
    }

    @Test func controlNotesShowOnlyWhileTheConnectionOffersTheCheck() async throws {
        let note = #"{"note": "control", "id": "n1", "kind": "recovered", "device_name": "Old iPhone", "short_id": "2e90d7a5", "at": 1}"#
        let unknown = #"{"note": "control", "id": "n2", "kind": "from_the_future", "device_name": "", "short_id": "", "at": 1}"#
        let json = #"{"projects": [], "sessions": [], "attention": [], "workspace_notes": [\#(note), \#(unknown)]}"#
        let decoder = HostJSONForTests.controlDecoder
        let snapshot = try decoder.decode(Snapshot.self, from: Data(json.utf8))
        let connection = FakeConnection(snapshot: snapshot)
        let host = try await pairedHost(connection, capabilities: ["control-check"])
        #expect(host.controlNotes.map(\.id) == ["n1"])
        #expect(host.inboxCount == 1)
        connection.yield(.connected(address: HostAddress(host: "studio.local"), level: .control, capabilities: []))
        try await eventually { host.controlNotes.isEmpty }
        #expect(host.inboxCount == 0)
    }

    @Test func eachNoteKindHasItsWordsAndAnUnknownOneNone() throws {
        let decoder = HostJSONForTests.controlDecoder
        func note(_ kind: String, more: Int? = nil, name: String = "Robin's iPhone") throws -> ControlNote {
            let extra = more.map { #", "more": \#($0)"# } ?? ""
            let json = #"{"id": "n", "kind": "\#(kind)", "device_name": "\#(name)", "short_id": "6d23aaa2", "at": 1\#(extra)}"#
            return try decoder.decode(ControlNote.self, from: Data(json.utf8))
        }
        #expect(ControlNoteWords(try note("recovered"), host: "Studio Mac")?.title == "A recovery code was used for Robin's iPhone (6d23aaa2)")
        #expect(ControlNoteWords(try note("not_allowed", more: 3, name: ""), host: "Studio Mac")?.title
            == "3 more entries about Face ID are not allowed")
        #expect(ControlNoteWords(try note("not_saved"), host: "Studio Mac")?.detail
            == "After Wiffletree restarts it may count again, and an exemption needs no face. Do it again on Studio Mac, or remove the device there.")
        #expect(ControlNoteWords(try note("something_new"), host: "Studio Mac") == nil)
    }

    /// The host lists council members once Hello says `councils`: one asks in the Inbox as "Agent".
    @Test func anItemInACouncilMembersNameShowsAgent() throws {
        let member = #"{"id": "m", "projectId": "p", "parentId": "s", "name": "council 1 · member 2", "role": "council_member", "provider": "codex", "status": "working"}"#
        let json = #"{"projects": [{"id": "p", "name": "Tide alerts"}], "sessions": [\#(member)], "attention": [{"id": "a", "projectId": "p", "sessionId": "m", "operationId": "question:1", "prompt": "Which?"}]}"#
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(json.utf8))
        #expect(InboxItem(try #require(snapshot.attention.first), in: snapshot).asker == "Agent")
    }

    @Test func theRecordsAreKeptOutOfBackupsAndGoWithTheHost() throws {
        let folder = URL.temporaryDirectory.appending(path: "FaceIDTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let records = FileSwitchRecords(directory: folder)
        let host = DeviceKey().id
        #expect(try records.record(of: host) == nil)
        let record = SwitchRecordForTests.make()
        try records.save(record, raising: [.off(wasOnAt: 1)], of: host)
        try records.save(record, raising: [.off(wasOnAt: 2), .olderOrDifferent(seenAt: 2)], of: host)
        #expect(records.warnings(of: host) == [.off(wasOnAt: 2), .olderOrDifferent(seenAt: 2)])
        records.dismiss(.off(wasOnAt: 2), of: host)
        #expect(records.warnings(of: host) == [.olderOrDifferent(seenAt: 2)])
        #expect(try records.record(of: host) == record)
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        try Data("not json".utf8).write(to: folder.appending(path: "\(host.hex).json"))
        #expect(throws: (any Error).self) { try records.record(of: host) }
        records.remove(host)
        #expect(try records.record(of: host) == nil)
    }
}

/// The snapshot decoder of a connection that offers the check, which reads Control's notes.
enum HostJSONForTests {
    static var controlDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.userInfo[CodingUserInfoKey(rawValue: "readsControlNotes")!] = true
        return decoder
    }
}

enum SwitchRecordForTests {
    static func make() -> SwitchRecord {
        let json = #"{"required": true, "number": 3, "change": "abababababababababababababababab", "saidNotOffered": false, "askedAt": 5}"#
        return try! JSONDecoder().decode(SwitchRecord.self, from: Data(json.utf8))
    }
}
