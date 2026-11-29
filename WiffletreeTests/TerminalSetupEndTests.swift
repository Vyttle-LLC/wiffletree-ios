import SwiftUI
import Testing
import UIKit
@testable import Wiffletree
import WiffletreeKit

/// Once the setup sheet is gone, by whichever way, setting up stops where it is.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(2)))
struct TerminalSetupEndTests {
    @MainActor
    final class Harness {
        let hostID = DeviceKey().id
        let host = FakeTerminalHost()
        let keyring = FakeKeyring()
        let memory = TerminalMemory(UserDefaults(suiteName: "tests.\(UUID())")!)
        lazy var terminal = makeTerminal()
        lazy var flow = TerminalSetupFlow(terminal: terminal)
        private let streams = AsyncStream<Void>.makeStream()

        func makeTerminal() -> HostTerminal {
            HostTerminal(hostID: hostID, hostName: "Studio Mac", host: host, keyring: keyring, memory: memory, deviceID: { nil })
        }

        var enrolments: Int { host.calls.count { $0 == "enroll" } }
        var forgets: Int { host.calls.count { $0 == "forget" } }

        /// Scans, and returns once setting up is held at `point`.
        /// - Parameter sheetShows: False where a real sheet says so itself.
        func scan(heldAt point: Point, sheetShows: Bool = true) async -> Task<Void, Never> {
            if sheetShows { flow.setActive(true) }
            let gate = streams.stream
            switch point {
            case .forget:
                memory.setOwesForget(true, hostID)
                host.set { $0.forgetGate = gate }
            case .check: host.set { $0.checkGate = gate }
            case .signature: keyring.next.hold(gate)
            case .enrolment: host.set { $0.enrollGate = gate }
            }
            flow.scan()
            let scanning = Task { await flow.scanned("code") }
            while !isHeld(at: point) { await Task.yield() }
            return scanning
        }

        private func isHeld(at point: Point) -> Bool {
            switch point {
            case .forget: forgets == 1
            case .check: host.calls.contains("check")
            case .signature: keyring.next.signatures == 1
            case .enrolment: enrolments == 1
            }
        }

        func release() {
            host.set { ($0.checkGate, $0.enrollGate, $0.forgetGate) = (nil, nil, nil) }
            keyring.next.hold(nil)
            streams.continuation.finish()
        }

        /// Nothing the flow would have done after `point` was done.
        func expectStopped(at point: Point) {
            #expect(keyring.made == (point == .check || point == .forget ? 0 : 1))
            #expect(keyring.next.signatures == (point == .check || point == .forget ? 0 : 1))
            #expect(enrolments == (point == .enrolment ? 1 : 0))
            #expect(keyring.kept(for: hostID) == nil)
            #expect(memory.keptKey(hostID) == nil)
            if point == .enrolment { #expect(forgets >= 1 || memory.owesForget(hostID)) }
        }
    }

    enum Point: CaseIterable { case forget, check, signature, enrolment }
    /// How the sheet goes.
    enum Way: CaseIterable { case cancel, swipe, hostRemoved, presenterGone, background }

    // MARK: - The flow

    @Test(arguments: Point.allCases)
    func endingTheFlowStopsItAtEachAwait(_ point: Point) async {
        let harness = Harness()
        let scanning = await harness.scan(heldAt: point)
        harness.flow.end()
        harness.release()
        await scanning.value
        harness.expectStopped(at: point)
        #expect(harness.flow.step == (point == .check ? .scanning : .working))
    }

    @Test func endingTakesFaceIDDown() async {
        let harness = Harness()
        harness.flow.setActive(true)
        harness.keyring.next.wait(true)
        harness.flow.scan()
        let scanning = Task { await harness.flow.scanned("code") }
        while harness.keyring.next.signatures == 0 { await Task.yield() }
        let start = ContinuousClock.now
        harness.flow.end()
        await scanning.value
        #expect(ContinuousClock.now - start < .seconds(5))
        harness.expectStopped(at: .signature)
    }

    @Test func anEndedFlowCannotBeMadeActiveAgain() async {
        let harness = Harness()
        let scanning = await harness.scan(heldAt: .check)
        harness.flow.end()
        harness.flow.setActive(true)
        harness.release()
        await scanning.value
        #expect(await harness.terminal.setUp(scanned: "code", attempt: harness.flow.attempt) == .ended)
        harness.expectStopped(at: .check)
    }

    /// The host is paired again with what is remembered of it: nothing may be owed to it by then.
    @Test func aRemovedHostIsOwedNothing() async {
        let harness = Harness()
        let scanning = await harness.scan(heldAt: .enrolment)
        harness.terminal.removed()
        #expect(!harness.memory.owesForget(harness.hostID))
        harness.release()
        await scanning.value
        #expect(!harness.memory.owesForget(harness.hostID) && harness.forgets == 0)
    }

    @Test func anEndedFlowScansNothing() async {
        let harness = Harness()
        harness.flow.scan()
        harness.flow.end()
        await harness.flow.scanned("code")
        harness.flow.scan()
        await harness.flow.scanned("code")
        #expect(harness.host.calls.isEmpty && harness.keyring.made == 0)
    }

    // MARK: - Setup's Face ID needs its screen

    @Test func withNoScreenNothingAsksFaceIDAndNothingIsSent() async {
        let harness = Harness()
        let attempt = TerminalSetupAttempt()
        #expect(await harness.terminal.setUp(scanned: "code", attempt: attempt) == .failed(TerminalKeyError.noScreen.localizedDescription))
        #expect(harness.keyring.next.signatures == 0 && harness.enrolments == 0)
    }

    @Test func anInactiveAppAsksNoFaceIDForSetup() async {
        let harness = Harness()
        harness.flow.setActive(false)
        harness.flow.scan()
        await harness.flow.scanned("code")
        #expect(harness.keyring.next.signatures == 0 && harness.enrolments == 0)
        guard case .failed = harness.flow.step else {
            Issue.record("Expected .failed, not \(harness.flow.step)")
            return
        }
    }

    @Test func faceIDsOwnSheetMakingTheAppInactiveDoesNotStopSetup() async {
        let harness = Harness()
        let scanning = await harness.scan(heldAt: .signature)
        harness.flow.setActive(false)
        harness.release()
        await scanning.value
        #expect(harness.flow.step == .done)
        #expect(harness.keyring.kept(for: harness.hostID) != nil)
    }

    /// A prompt that gives up when taken down, as a real one does.
    @Test func faceIDsOwnSheetMakingTheAppInactiveTakesNoPromptDown() async throws {
        let harness = Harness()
        harness.flow.setActive(true)
        harness.keyring.next.wait(true)
        harness.flow.scan()
        let scanning = Task { await harness.flow.scanned("code") }
        while harness.keyring.next.signatures == 0 { await Task.yield() }
        harness.flow.setActive(false)
        try await Task.sleep(for: .milliseconds(100))
        #expect(harness.flow.step == .working)
        harness.flow.end()
        await scanning.value
    }

    // MARK: - An enrolment that was sent

    /// Owed at once, so it outlives the app being ended while the answer is awaited.
    @Test func aForgetIsOwedAsSoonAsASentEnrolmentIsCancelled() async {
        let harness = Harness()
        let scanning = await harness.scan(heldAt: .enrolment)
        harness.host.set { $0.offline = true }
        harness.flow.end()
        #expect(harness.memory.owesForget(harness.hostID))
        #expect(harness.makeTerminal().setup == .offUntold)
        harness.release()
        await scanning.value
        #expect(harness.memory.owesForget(harness.hostID))
        #expect(harness.terminal.setup == .offUntold)

        harness.host.set { $0.offline = false }
        await harness.terminal.refresh()
        #expect(harness.forgets >= 1 && !harness.memory.owesForget(harness.hostID))
        #expect(harness.terminal.setup == .off)
    }

    /// The host had answered the forget before the enrolment it is for.
    @Test func aForgetToldBeforeTheAnswerCameIsToldAgain() async {
        let harness = Harness()
        let scanning = await harness.scan(heldAt: .enrolment)
        harness.flow.end()
        await harness.terminal.refresh()
        let before = harness.forgets
        harness.release()
        await scanning.value
        #expect(harness.forgets == before + 1)
    }

    @Test(arguments: [TerminalEnrollment.waiting, .alreadyUsed])
    func whateverTheAnswerACancelledEnrolmentIsForgotten(_ answer: TerminalEnrollment) async {
        let harness = Harness()
        harness.host.set { $0.enrollment = answer }
        let scanning = await harness.scan(heldAt: .enrolment)
        harness.flow.end()
        harness.release()
        await scanning.value
        harness.expectStopped(at: .enrolment)
        #expect(harness.terminal.setup == .off)
    }

    @Test func anEnrolmentWhoseAnswerWasLostIsForgottenToo() async {
        let harness = Harness()
        harness.host.set { $0.enrollFails = true }
        let scanning = await harness.scan(heldAt: .enrolment)
        harness.flow.end()
        harness.release()
        await scanning.value
        harness.expectStopped(at: .enrolment)
    }

    @Test func endingAfterTheKeyIsKeptUndoesNothing() async {
        let harness = Harness()
        harness.flow.setActive(true)
        harness.flow.scan()
        await harness.flow.scanned("code")
        #expect(harness.flow.step == .done)
        harness.flow.end()
        #expect(!harness.memory.owesForget(harness.hostID) && harness.forgets == 0)
        #expect(harness.keyring.kept(for: harness.hostID) != nil)
        #expect(harness.terminal.setup == .waiting(hasOurKey: true))
    }

    /// A second sheet's key must not be undone by the first's late answer.
    @Test func noSetupBeginsWhileAnEarlierOneIsStillFinishing() async {
        let harness = Harness()
        let scanning = await harness.scan(heldAt: .enrolment)
        harness.flow.end()
        guard case .failed = await harness.terminal.setUp(scanned: "code") else {
            Issue.record("It began")
            return
        }
        #expect(harness.keyring.made == 1)
        harness.release()
        await scanning.value
        #expect(await harness.terminal.setUp(scanned: "code") == .asked)
    }

    @Test(arguments: [Point.signature, .enrolment])
    func turningOffEndsASetup(_ point: Point) async {
        let harness = Harness()
        let scanning = await harness.scan(heldAt: point)
        await harness.terminal.turnOff()
        harness.release()
        await scanning.value
        harness.expectStopped(at: point)
    }

    // MARK: - The sheet itself

    @MainActor @Observable
    final class Place {
        var isPresented = true
        var hasPresenter = true
        var phase = ScenePhase.active
    }

    private struct Presenter: View {
        @Bindable var place: Place
        let flow: TerminalSetupFlow

        var body: some View {
            VStack {
                if place.hasPresenter {
                    Color.gray.sheet(isPresented: $place.isPresented) { TerminalSetupView(flow: flow) }
                }
            }
            .environment(\.scenePhase, place.phase)
        }
    }

    @Test(arguments: Way.allCases, Point.allCases)
    func theSheetGoingEndsTheFlow(_ way: Way, _ point: Point) async throws {
        let harness = Harness()
        let rig = try TerminalVouchingTests.Rig()
        let place = Place()
        rig.window.rootViewController = UIHostingController(rootView: Presenter(place: place, flow: harness.flow))
        rig.window.isHidden = false
        defer { rig.window.isHidden = true }
        let root = try #require(rig.window.rootViewController)
        for _ in 0..<200 where root.presentedViewController == nil { try await Task.sleep(for: .milliseconds(10)) }
        await rig.settle()
        let scanning = await harness.scan(heldAt: point, sheetShows: false)

        switch way {
        case .cancel: place.isPresented = false
        case .swipe: root.presentedViewController?.dismiss(animated: true)
        case .hostRemoved: harness.terminal.removed()
        case .presenterGone: place.hasPresenter = false
        case .background: place.phase = .background
        }
        for _ in 0..<200 where !harness.flow.hasEnded { try await Task.sleep(for: .milliseconds(10)) }
        #expect(harness.flow.hasEnded)
        harness.release()
        await scanning.value
        #expect(harness.keyring.kept(for: harness.hostID) == nil)
        #expect(harness.enrolments == (point == .enrolment ? 1 : 0))
        #expect(harness.keyring.made == (point == .check || point == .forget ? 0 : 1))
    }
}
