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
    var time = Date(timeIntervalSince1970: 1_000_000)
    lazy var terminal = makeTerminal()

    /// Another launch of the app: what is in memory is gone.
    func makeTerminal() -> HostTerminal {
        HostTerminal(
            hostID: hostID, hostName: "Studio Mac", host: host, keyring: keyring, memory: memory,
            deviceID: { [ownID] in ownID }, now: { [unowned self] in time }, makeSurface: { FakeSurface() })
    }

    func allow() {
        let key = keyring.kept(for: hostID)?.id
        host.set { ($0.enabled, $0.pending, $0.keyID) = (true, false, key) }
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
        guard case .failed = await harness.terminal.setUp(scanned: "code") else { return #expect(Bool(false)) }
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
        harness.host.set { ($0.enrollment, $0.pending) = (.alreadyUsed, true) }
        #expect(await harness.terminal.setUp(scanned: "code") == .alreadyUsed)
        #expect(harness.terminal.setup == .alreadyUsed)
        #expect(harness.keyring.kept(for: harness.hostID) == nil)
    }

    /// The words the human allows on come only from the host's answer to this process.
    @Test func theMacHasThisKeyIsSaidOnlyWhileTheAnswerIsFresh() async {
        harness.host.set { $0.pending = true }
        await harness.terminal.refresh()
        #expect(harness.terminal.setup == .waiting(hasOurKey: false))

        _ = await harness.terminal.setUp(scanned: "code")
        #expect(harness.terminal.setup == .waiting(hasOurKey: true))
        harness.terminal.disconnected()
        #expect(harness.terminal.setup == .waiting(hasOurKey: false))

        _ = await harness.terminal.setUp(scanned: "code")
        harness.time += HostTerminal.requestLifetime
        #expect(harness.terminal.setup == .waiting(hasOurKey: false))

        _ = await harness.terminal.setUp(scanned: "code")
        harness.host.set { $0.pending = false }
        await harness.terminal.refresh()
        harness.host.set { $0.pending = true }
        await harness.terminal.refresh()
        #expect(harness.terminal.setup == .waiting(hasOurKey: false))

        let relaunched = harness.makeTerminal()
        await relaunched.refresh()
        #expect(relaunched.setup == .waiting(hasOurKey: false))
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

    @Test func turningOffDeletesTheKeyAtOnceAndTellsTheHostWhenItCan() async {
        _ = await harness.terminal.setUp(scanned: "code")
        harness.allow()
        await harness.terminal.refresh()
        harness.host.set { $0.offline = true }

        await harness.terminal.turnOff()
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

    @Test func aCodeReadBeforeScanningOrTwiceSetsUpOnce() async {
        let flow = TerminalSetupFlow(terminal: harness.terminal)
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
