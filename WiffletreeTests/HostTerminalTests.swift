import Foundation
import LocalAuthentication
import Testing
@testable import Wiffletree
import WiffletreeKit

@MainActor
private final class Harness {
    let hostID = DeviceKey().id
    let ownID = DeviceKey().id
    let host = FakeTerminalHost()
    let keyring = FakeKeyring()
    let memory = TerminalMemory(UserDefaults(suiteName: "tests.\(UUID())")!)
    var clock = ContinuousClock.now
    lazy var terminal = makeTerminal()

    /// Another launch of the app: what is in memory is gone.
    func makeTerminal() -> HostTerminal {
        HostTerminal(
            hostID: hostID, hostName: "Studio Mac", host: host, keyring: keyring, memory: memory,
            deviceID: { [ownID] in ownID }, elapsed: { [weak self] in self?.clock ?? .now }, makeSurface: { FakeSurface() })
    }

    /// Asks for the status, and does `work` before the host's answer of now arrives.
    func whileStatusIsAsked(_ work: () async -> Void) async {
        let (gate, release) = AsyncStream<Void>.makeStream()
        host.set { $0.statusGate = gate }
        let asked = host.calls.count
        let asking = Task { await terminal.refresh() }
        while host.calls.count == asked { await Task.yield() }
        host.set { $0.statusGate = nil }
        await work()
        release.finish()
        await asking.value
    }

    func allow() {
        let key = keyring.kept(for: hostID)?.id
        host.set { ($0.enabled, $0.pendingKeyID, $0.keyID) = (true, nil, key) }
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct HostTerminalTests {
    private let harness = Harness()

    @Test func settingUpTriesTheKeyOnceThenSaysTheMacHasItAndIsOnOnceAllowed() async {
        let terminal = harness.terminal
        #expect(terminal.setup == .unknown)
        await terminal.refresh()
        #expect(terminal.setup == .off)

        #expect(await terminal.setUp(scanned: "code") == .asked)
        #expect(terminal.setup == .waiting(hasOurKey: true))
        #expect(harness.keyring.next.signatures == 1)
        #expect(harness.host.enrolled == harness.keyring.next.publicKey)
        #expect(!terminal.canOpen)

        harness.allow()
        await terminal.refresh()
        #expect(terminal.setup == .on(harness.keyring.next.id))
        #expect(terminal.canOpen)
    }

    @Test(arguments: [TerminalKeyError.cancelled, .notMatched, .lockedOut, .lost])
    func aFaceIDThatDoesNotWorkSendsNothing(_ failure: TerminalKeyError) async {
        harness.keyring.next.fail(failure)
        #expect(await harness.terminal.setUp(scanned: "code") == .failed(failure.localizedDescription))
        #expect(!harness.host.calls.contains("enroll"))
        #expect(harness.keyring.kept(for: harness.hostID) == nil)
    }

    @Test func aKeyWhoseSignatureIsWrongIsNotSent() async {
        harness.keyring.next.signWrongly()
        guard case .failed = await harness.terminal.setUp(scanned: "code") else {
            Issue.record("Expected .failed")
            return
        }
        #expect(!harness.host.calls.contains("enroll"))
    }

    @Test func withNoFaceIDNothingIsMadeOrSent() async {
        harness.keyring.setUnavailable()
        #expect(await harness.terminal.setUp(scanned: "code") == .failed(TerminalKeyError.faceIDUnavailable.localizedDescription))
        #expect(!harness.host.calls.contains("enroll"))
    }

    @Test func aRefusedCodeShowsTheHostsWordsAndKeepsNoKey() async {
        harness.host.set { $0.enrollment = .refused("That code no longer works. Show a new one on Studio Mac") }
        #expect(await harness.terminal.setUp(scanned: "code") == .failed("That code no longer works. Show a new one on Studio Mac"))
        #expect(harness.keyring.kept(for: harness.hostID) == nil)
        await harness.terminal.refresh()
        #expect(harness.terminal.setup == .off)
    }

    @Test func aUsedCodeWarnsAndKeepsNoKeyEvenWhileAnotherRequestWaits() async {
        harness.host.set { ($0.enrollment, $0.pendingKeyID) = (.alreadyUsed, DeviceKey().id) }
        #expect(await harness.terminal.setUp(scanned: "code") == .alreadyUsed)
        #expect(harness.terminal.setup == .alreadyUsed)
        #expect(harness.keyring.kept(for: harness.hostID) == nil)
        // It is over once the host says no request waits.
        harness.host.set { $0.pendingKeyID = nil }
        await harness.terminal.refresh()
        #expect(harness.terminal.setup == .off)
    }

    /// The first scan's key waits, and the same code scanned again is answered "already used". The
    /// Mac's card warns, so nothing here may vouch, after a relaunch either.
    @Test func aCodeScannedTwiceIsNotVouchedForEvenAfterARelaunch() async {
        _ = await harness.terminal.setUp(scanned: "code")
        harness.host.set { $0.enrollment = .alreadyUsed }
        _ = await harness.terminal.setUp(scanned: "code")
        #expect(harness.terminal.setup == .alreadyUsed)
        let relaunched = harness.makeTerminal()
        await relaunched.refresh()
        #expect(relaunched.setup == .waiting(hasOurKey: false))
    }

    // MARK: - Whether the Mac has this iPhone's key

    @Test func aRequestWithThisIPhonesKeyIsVouchedForAndOneWithAnotherIsNot() async {
        _ = await harness.terminal.setUp(scanned: "code")
        #expect(harness.terminal.setup == .waiting(hasOurKey: true))
        harness.host.set { $0.pendingKeyID = DeviceKey().id }
        await harness.terminal.refresh()
        #expect(harness.terminal.setup == .waiting(hasOurKey: false))
    }

    @Test func aKeyThatBeginsAlikeIsNotThisIPhones() async throws {
        _ = await harness.terminal.setUp(scanned: "code")
        let own = harness.keyring.next.id.hex
        let alike = try #require(KeyID(hex: own.dropLast() + (own.hasSuffix("0") ? "1" : "0")))
        harness.host.set { $0.pendingKeyID = alike }
        await harness.terminal.refresh()
        #expect(harness.terminal.setup == .waiting(hasOurKey: false))
    }

    @Test func anothersRequestIsWarnedOfEvenWhileTerminalIsOn() async {
        _ = await harness.terminal.setUp(scanned: "code")
        harness.allow()
        harness.host.set { $0.pendingKeyID = DeviceKey().id }
        await harness.terminal.refresh()
        #expect(harness.terminal.setup == .waiting(hasOurKey: false))
    }

    @Test func noRequestWaitingEndsIt() async {
        _ = await harness.terminal.setUp(scanned: "code")
        harness.host.set { $0.pendingKeyID = nil }
        await harness.terminal.refresh()
        #expect(harness.terminal.setup == .off)
    }

    /// Half a second short of the five, which the row's redraw may take.
    @Test(arguments: [true, false])
    func anAnswerOlderThanItMayBeVouchesForNothing(isOurs: Bool) async {
        _ = await harness.terminal.setUp(scanned: "code")
        if !isOurs { harness.host.set { $0.pendingKeyID = DeviceKey().id } }
        await harness.terminal.refresh()
        harness.clock += .milliseconds(4500)
        #expect(harness.terminal.setup == .waiting(hasOurKey: isOurs))
        harness.clock += .milliseconds(1)
        #expect(harness.terminal.setup == .unknown)

        // A try that fails keeps the old answer, and it stays old.
        harness.host.set { $0.offline = true }
        await harness.terminal.refresh()
        #expect(harness.terminal.setup == .unknown)
        harness.host.set { $0.offline = false }
        await harness.terminal.refresh()
        #expect(harness.terminal.setup == .waiting(hasOurKey: isOurs))
    }

    @Test func timePassingIsSeenByWhatDrawsIt() async {
        _ = await harness.terminal.setUp(scanned: "code")
        await confirmation { drawn in
            withObservationTracking { _ = harness.terminal.setup } onChange: { drawn() }
            harness.terminal.timePassed()
        }
    }

    @Test func aReplyThatTookTooLongIsOldWhenItComes() async {
        _ = await harness.terminal.setUp(scanned: "code")
        await harness.whileStatusIsAsked { harness.clock += .seconds(6) }
        #expect(harness.terminal.setup == .unknown)
    }

    @Test func aStatusInFlightWhenTheConnectionDropsVouchesForNothing() async {
        _ = await harness.terminal.setUp(scanned: "code")
        await harness.whileStatusIsAsked { harness.terminal.disconnected() }
        #expect(harness.terminal.setup == .unknown)
        await harness.terminal.refresh()
        #expect(harness.terminal.setup == .waiting(hasOurKey: true))
    }

    /// One asked for while the request was this iPhone's, answered after a later one that says it
    /// is another's.
    @Test func anEarlierStatusDoesNotUndoALaterOneWhenTheRequestChanged() async {
        _ = await harness.terminal.setUp(scanned: "code")
        await harness.whileStatusIsAsked {
            harness.clock += .seconds(1)
            harness.host.set { $0.pendingKeyID = DeviceKey().id }
            await harness.terminal.refresh()
            #expect(harness.terminal.setup == .waiting(hasOurKey: false))
        }
        #expect(harness.terminal.setup == .waiting(hasOurKey: false))
    }

    @Test func aRelaunchVouchesForTheKeptKeyOnceTheHostSaysSo() async {
        _ = await harness.terminal.setUp(scanned: "code")
        let relaunched = harness.makeTerminal()
        #expect(relaunched.setup == .unknown)
        await relaunched.refresh()
        #expect(relaunched.setup == .waiting(hasOurKey: true))
    }

    /// Nothing but `waiting` leads to a kept key, so a request of which that was never heard is not vouched for.
    @Test func aRequestWhoseAnswerNeverCameIsNotVouchedFor() async {
        harness.host.set { $0.pendingKeyID = harness.keyring.next.id }
        await harness.terminal.refresh()
        #expect(harness.terminal.setup == .waiting(hasOurKey: false))
    }

    @Test func anotherKeyInForceIsNotThisIPhones() async {
        harness.host.set { ($0.enabled, $0.keyID) = (true, DeviceKey().id) }
        await harness.terminal.refresh()
        #expect(harness.terminal.setup == .off)
        #expect(!harness.terminal.canOpen)
    }

    @Test func aChangeOfFacesLeadsBackToSetup() async {
        _ = await harness.terminal.setUp(scanned: "code")
        harness.allow()
        harness.keyring.next.lose()
        await harness.terminal.refresh()
        #expect(harness.terminal.setup == .keyLost)
        #expect(!harness.terminal.canOpen)
    }

    /// With the old shell ended at the host, as allowing the new key does, or still there.
    @Test(arguments: [false, true], [false, true])
    func aTerminalOpensAgainOnceItIsSetUpAnew(closes: Bool, remains: Bool) async throws {
        _ = await harness.terminal.setUp(scanned: "code")
        harness.allow()
        await harness.terminal.refresh()
        let first = try #require(harness.terminal.openScreen())
        first.show(isActive: true)
        for _ in 0..<300 where !first.holdsShell { try await Task.sleep(for: .milliseconds(10)) }
        harness.keyring.next.lose()
        await harness.host.shell.askToAttach()
        for _ in 0..<300 where first.state != .keyLost { try await Task.sleep(for: .milliseconds(10)) }
        #expect(first.state == .keyLost)
        // Closed or not, as when it is set up again from another device's screen.
        if closes { harness.terminal.closedScreen() }
        harness.keyring.renew()
        #expect(await harness.terminal.setUp(scanned: "code") == .asked)
        harness.allow()
        let shell = FakeShell(id: "t2")
        let old = harness.host.shell
        harness.host.set { state in
            state.shell = shell
            state.sessions = remains ? [("t1", 1)] : []
        }
        for _ in 0..<300 where old.lettingGo == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(old.lettingGo == 1)
        await harness.terminal.refresh()
        let second = try #require(harness.terminal.openScreen())
        #expect(second !== first)
        second.show(isActive: true)
        for _ in 0..<300 where !second.holdsShell { try await Task.sleep(for: .milliseconds(10)) }
        shell.yield(.attached)
        for _ in 0..<300 where second.state != .attached { try await Task.sleep(for: .milliseconds(10)) }
        #expect(second.state == .attached)
        #expect(harness.host.calls.contains(remains ? "attach t1" : "open"))
    }

    @Test func aScreenThatSaysToSetUpAgainGoesWhenItIsClosed() async throws {
        _ = await harness.terminal.setUp(scanned: "code")
        harness.allow()
        await harness.terminal.refresh()
        let screen = try #require(harness.terminal.openScreen())
        screen.show(isActive: true)
        for _ in 0..<300 where !screen.holdsShell { try await Task.sleep(for: .milliseconds(10)) }
        harness.keyring.next.lose()
        await harness.host.shell.askToAttach()
        for _ in 0..<300 where screen.state != .keyLost { try await Task.sleep(for: .milliseconds(10)) }
        harness.terminal.closedScreen()
        #expect(harness.terminal.screen == nil && !screen.holdsShell)
    }

    /// Forgetting a key clears the same things whichever way it is forgotten.
    @Test(arguments: ["turnOff", "removed", "cancelled", "alreadyUsed"])
    func nothingIsLeftOfAForgottenKey(_ way: String) async throws {
        let terminal = harness.terminal
        _ = await terminal.setUp(scanned: "code")
        harness.allow()
        await terminal.refresh()
        let screen = try #require(terminal.openScreen())
        screen.show(isActive: true)
        for _ in 0..<300 where !screen.holdsShell { try await Task.sleep(for: .milliseconds(10)) }
        switch way {
        case "turnOff": await terminal.turnOff()
        case "removed": terminal.removed()
        case "cancelled":
            let (gate, release) = AsyncStream<Void>.makeStream()
            harness.host.set { $0.enrollGate = gate }
            let attempt = TerminalSetupAttempt()
            attempt.gate.open()
            let enrolments = harness.host.calls.count { $0 == "enroll" }
            let setting = Task { await terminal.setUp(scanned: "code", attempt: attempt) }
            while harness.host.calls.count(where: { $0 == "enroll" }) == enrolments { await Task.yield() }
            attempt.end()
            release.finish()
            _ = await setting.value
        default:
            harness.host.set { ($0.enabled, $0.keyID, $0.enrollment) = (false, nil, .alreadyUsed) }
            await terminal.refresh()
            _ = await terminal.setUp(scanned: "code")
        }
        #expect(harness.keyring.kept(for: harness.hostID) == nil && harness.memory.keptKey(harness.hostID) == nil)
        #expect(!screen.holdsShell)
    }

    /// iOS deletes the key with the passcode, while the Mac's switch is still on.
    @Test func aKeyIOSDeletedIsSaidAndTerminalCanBeTurnedOff() async {
        _ = await harness.terminal.setUp(scanned: "code")
        harness.allow()
        harness.keyring.delete(for: harness.hostID)
        let relaunched = harness.makeTerminal()
        await relaunched.refresh()
        #expect(relaunched.setup == .keyGone)
        #expect(!relaunched.canOpen)

        await relaunched.turnOff()
        #expect(harness.host.calls.contains("forget"))
        #expect(relaunched.setup == .off)
        #expect(harness.memory.keptKey(harness.hostID) == nil)
    }

    @Test func aKeyThisIPhoneNeverKeptIsNotCalledGone() async {
        _ = await harness.terminal.setUp(scanned: "code")
        harness.keyring.delete(for: harness.hostID)
        harness.host.set { ($0.enabled, $0.pendingKeyID, $0.keyID) = (true, nil, DeviceKey().id) }
        await harness.terminal.refresh()
        #expect(harness.terminal.setup == .off)
    }

    // MARK: - Leaving while it opens

    /// The shell that comes keeps the signer it was opened with, so the screen that has its gate
    /// must be the one that shows next.
    @Test func leavingWhileItOpensKeepsTheScreenThatTheShellAsksThrough() async throws {
        _ = await harness.terminal.setUp(scanned: "code")
        harness.allow()
        await harness.terminal.refresh()
        let (gate, release) = AsyncStream<Void>.makeStream()
        harness.host.set { $0.openGate = gate }
        let screen = try #require(harness.terminal.openScreen())
        screen.show(isActive: true)
        while !harness.host.calls.contains("open") || harness.keyring.next.signatures < 2 { await Task.yield() }
        screen.hide()
        harness.terminal.closedScreen()
        release.finish()
        for _ in 0..<300 where !screen.holdsShell { try await Task.sleep(for: .milliseconds(10)) }

        let again = try #require(harness.terminal.openScreen())
        #expect(again === screen)
        again.show(isActive: true)
        let before = harness.keyring.next.signatures
        await harness.host.shell.askToAttach()
        #expect(harness.keyring.next.signatures == before + 1)
    }

    @Test func turningOffWhileItOpensHoldsNoShell() async throws {
        _ = await harness.terminal.setUp(scanned: "code")
        harness.allow()
        await harness.terminal.refresh()
        let (gate, release) = AsyncStream<Void>.makeStream()
        harness.host.set { $0.openGate = gate }
        let screen = try #require(harness.terminal.openScreen())
        screen.show(isActive: true)
        while harness.keyring.next.signatures < 2 { await Task.yield() }
        await harness.terminal.turnOff()
        release.finish()
        for _ in 0..<300 where screen.isOpening { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!screen.holdsShell)
        #expect(harness.host.shell.closed == 1)
    }

    @Test func turningOffDeletesTheKeyAtOnceAndTellsTheHostWhenItCan() async {
        _ = await harness.terminal.setUp(scanned: "code")
        harness.allow()
        await harness.terminal.refresh()
        harness.host.set { $0.offline = true }

        await harness.terminal.turnOff()
        #expect(harness.terminal.setup == .offUntold)
        #expect(harness.keyring.kept(for: harness.hostID) == nil)
        #expect(!harness.terminal.canOpen)
        #expect(harness.memory.owesForget(harness.hostID))

        harness.host.set { $0.offline = false }
        await harness.makeTerminal().refresh()
        #expect(harness.host.calls.last(where: { $0 != "status" }) == "forget")
        #expect(!harness.memory.owesForget(harness.hostID))
    }

    @Test func aForgetOwedGoesBeforeANewSetup() async {
        harness.memory.setOwesForget(true, harness.hostID)
        _ = await harness.terminal.setUp(scanned: "code")
        #expect(harness.host.calls.filter { $0 == "forget" || $0 == "enroll" } == ["forget", "enroll"])
        #expect(harness.terminal.setup == .waiting(hasOurKey: true))
    }

    @Test func aStatusAskedForBeforeASetupDoesNotUndoIt() async {
        let (gate, release) = AsyncStream<Void>.makeStream()
        harness.host.set { $0.statusGate = gate }
        async let stale: Void = harness.terminal.refresh()
        while !harness.host.calls.contains("status") { await Task.yield() }
        harness.host.set { $0.statusGate = nil }
        _ = await harness.terminal.setUp(scanned: "code")
        release.finish()
        await stale
        #expect(harness.terminal.setup == .waiting(hasOurKey: true))
    }

    @Test func removingTheHostDeletesItsKey() async {
        _ = await harness.terminal.setUp(scanned: "code")
        harness.terminal.removed()
        #expect(harness.keyring.kept(for: harness.hostID) == nil)
    }

    @Test func otherDevicesCanBeStoppedOrTurnedOffAndThisOneIsApart() async throws {
        let lost = TerminalDevice.fake("Lost iPhone", sessions: [.fake("t9")])
        let own = TerminalDevice.fake("This iPhone", id: harness.ownID)
        harness.host.set { $0.devices = [own, lost] }
        let devices = try await harness.terminal.devices()
        #expect(devices.others == [lost])
        #expect(devices.own == own)

        try await harness.terminal.stop(lost.sessions[0], of: lost)
        try await harness.terminal.turnOff(lost)
        #expect(Array(harness.host.calls.suffix(2)) == ["stop t9 of \(lost.deviceID.short)", "turnOff \(lost.deviceID.short)"])
    }

    // MARK: - Scanning

    @Test func aCodeForSomethingElseIsRefusedBeforeAKeyIsMade() async {
        harness.host.set { $0.checkError = .setupCodeForAnotherHost }
        let flow = TerminalSetupFlow(terminal: harness.terminal)
        flow.scan()
        await flow.scanned("another Mac's")
        #expect(flow.step == .scanning)
        #expect(flow.scanError == TerminalError.setupCodeForAnotherHost.localizedDescription)
        #expect(harness.keyring.made == 0)
    }

    /// Leaving the scanner for a wrong code would start the camera again on the same code.
    @Test func theScannerStaysWhileACodeIsChecked() async {
        harness.host.set { $0.checkError = .notASetupCode }
        let flow = TerminalSetupFlow(terminal: harness.terminal)
        flow.scan()
        var steps: [TerminalSetupFlow.Step] = []
        let watching = Task { @MainActor in
            for await step in Observations({ flow.step }) { steps.append(step) }
        }
        await flow.scanned("a pairing code")
        await flow.scanned("a pairing code")
        try? await Task.sleep(for: .milliseconds(50))
        watching.cancel()
        #expect(!steps.contains(.working) && flow.step == .scanning)
    }

    @Test func aCodeReadBeforeScanningOrTwiceSetsUpOnce() async {
        let flow = TerminalSetupFlow(terminal: harness.terminal)
        flow.setActive(true)
        await flow.scanned("code")
        #expect(harness.host.calls.isEmpty)
        flow.scan()
        await flow.scanned("code")
        await flow.scanned("code")
        #expect(flow.step == .done)
        #expect(harness.host.calls.filter { $0 == "enroll" }.count == 1)
    }

    @Test func faceIDsAnswersAreToldApart() {
        let expected: [(LAError.Code, TerminalKeyError)] = [
            (.authenticationFailed, .notMatched), (.userFallback, .notMatched), (.biometryLockout, .lockedOut),
            (.userCancel, .cancelled), (.systemCancel, .cancelled), (.biometryNotEnrolled, .lost),
            (.biometryNotAvailable, .faceIDUnavailable), (.notInteractive, .noScreen)
        ]
        for (code, error) in expected { #expect(TerminalKeyError(faceID: LAError(code)) == error) }
    }

    @Test(arguments: [Int64.min, -1, 0, 1, 1 << 53, .max])
    func noTimeTheHostGivesCrashesTheRows(_ time: Int64) {
        let summary = TerminalSummary.fake("t", openedAt: time, endsAt: time)
        #expect(summary.away(at: .now) != nil)
        #expect(!summary.opened.formatted(date: .omitted, time: .shortened).isEmpty)
    }

    @Test func awayTimeIsShownWithWhatIsLeft() {
        let now = Date(timeIntervalSince1970: 0)
        #expect(TerminalSummary.fake("t", endsAt: 8 * 60_000).away(at: now) == "Away 2 min · ends in 8 min if you don’t return")
        #expect(TerminalSummary.fake("t", attached: true).away(at: now) == nil)
    }
}

@MainActor
struct TerminalsTests {
    @Test func terminalIsOfferedOnlyWithTheCapabilityAndControlAndStaysWhileReconnecting() async throws {
        let paired = PairedHost.fake("Studio Mac")
        let connection = FakeConnection()
        let terminals = Terminals(keyring: FakeKeyring(), memory: TerminalMemory(UserDefaults(suiteName: "tests.\(UUID())")!), deviceID: { nil })
        _ = terminals.access(to: paired)
        let host = LiveHost(id: .paired(paired.id), paired: paired, lastSeen: nil, connect: { connection })
        let address = HostAddress(host: "192.168.1.20")

        func offered(after state: ConnectionState, _ arrived: @escaping () -> Bool) async throws -> Bool {
            connection.yield(state)
            for _ in 0..<200 where !arrived() { try await Task.sleep(for: .milliseconds(10)) }
            return terminals.terminal(of: host) != nil
        }
        #expect(try await !offered(after: .connected(address: address, level: .control, capabilities: [])) { host.isConnected })
        #expect(try await !offered(after: .connected(address: address, level: .viewOnly, capabilities: ["terminal"])) { host.level == .viewOnly })
        #expect(try await offered(after: .connected(address: address, level: .control, capabilities: ["terminal"])) { host.offersTerminal })
        terminals.removed(paired.id)
        #expect(terminals.terminal(of: host) == nil)
    }

    @Test func theDemoHasNoTerminal() {
        let demo = LiveHost(id: .demo, paired: nil, lastSeen: nil, connect: { DemoHostConnection() })
        #expect(Terminals(keyring: FakeKeyring(), deviceID: { nil }).terminal(of: demo) == nil)
    }
}
