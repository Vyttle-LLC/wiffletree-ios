import Foundation
import Testing
import UIKit
@testable import Wiffletree
import WiffletreeKit

@MainActor
private final class Harness {
    let hostID = DeviceKey().id
    let host = FakeTerminalHost()
    let keyring = FakeKeyring()
    let surface: FakeSurface
    var time = Date(timeIntervalSince1970: 1_000_000)
    let gate = TerminalPromptGate()
    lazy var model = TerminalScreenModel(
        hostName: "Studio Mac", host: host,
        signer: FaceIDSigner(keyring: keyring, host: hostID, hostName: "Studio Mac", gate: gate),
        gate: gate, makeSurface: { [surface] in surface }, now: { [weak self] in self?.time ?? .now })

    var key: SoftwareKey { keyring.next }
    var shell: FakeShell { host.shell }

    init(surface: FakeSurface = FakeSurface()) {
        self.surface = surface
        try! keyring.save(keyring.next, for: hostID)
    }

    func open() async throws {
        model.show(isActive: true)
        try await eventually { self.model.holdsShell }
        shell.yield(.attached)
        try await eventually { self.model.state == .attached }
    }

    /// A shell left open on the host, which an attach signs for.
    func attach(isActive: Bool = true) async throws {
        host.set { $0.sessions = [("t1", 1)] }
        model.show(isActive: isActive)
        try await eventually { self.model.holdsShell }
    }
}

@MainActor
private func eventually(_ condition: () -> Bool) async throws {
    for _ in 0..<300 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    #expect(condition())
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct TerminalScreenTests {
    @Test func openingAsksFaceIDOnceAndDrawsBeforeItSaysSo() async throws {
        let harness = Harness()
        try await harness.open()
        #expect(harness.key.signatures == 1)
        harness.shell.print("hello")
        try await eventually { harness.shell.drawn == [5] }
        #expect(await harness.surface.text == "hello")
    }

    @Test func aNetworkNotAllowedIsSaidBeforeFaceID() async throws {
        let harness = Harness()
        harness.host.set { $0.networkAllowed = false }
        harness.model.show(isActive: true)
        try await eventually { harness.model.state == .networkNotAllowed }
        #expect(harness.key.signatures == 0)
        harness.host.set { $0.networkAllowed = true }
        harness.model.tryAgain()
        try await eventually { harness.model.holdsShell }
    }

    @Test(arguments: [
        (TerminalKeyError.notMatched, "Face ID didn’t match. Terminal stays closed."),
        (.cancelled, "Face ID was cancelled. Terminal stays closed."),
        (.lockedOut, "Face ID is locked. Unlock this iPhone with its passcode, then try again. Terminal stays closed.")
    ])
    func aFailedFaceIDKeepsTerminalClosedUntilAskedAgain(_ failure: TerminalKeyError, _ words: String) async throws {
        let harness = Harness()
        harness.key.fail(failure)
        harness.model.show(isActive: true)
        try await eventually { harness.model.state == .faceIDFailed(words) }
        // The system's sheet made the app inactive, and now active again: that asks nothing.
        harness.model.setActive(false)
        harness.model.setActive(true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(harness.key.signatures == 1)

        harness.key.fail(nil)
        harness.model.tryAgain()
        try await eventually { harness.model.holdsShell }
        #expect(harness.key.signatures == 2)
    }

    @Test func aLostKeyLeadsToSetup() async throws {
        let harness = Harness()
        harness.key.lose()
        harness.model.show(isActive: true)
        try await eventually { harness.model.state == .keyLost }
    }

    @Test func aShellLeftOpenIsAttachedToAndNoSecondOneOpens() async throws {
        let harness = Harness()
        try await harness.attach()
        #expect(harness.host.calls.contains("attach t1"))
        #expect(!harness.host.calls.contains("open"))
    }

    // MARK: - Typing

    @Test func typingReachesTheShellOnlyWhileAttachedAndIsOtherwiseRefusedVisibly() async throws {
        let harness = Harness()
        try await harness.open()
        await harness.model.send(Data("a".utf8))
        #expect(harness.shell.typed == Data("a".utf8) && harness.model.typingRefused == nil)

        for event in [TerminalSession.Event.reattaching, .askingFaceID, .paused(.faceIDNeeded), .paused(.refused("No"))] {
            let before = harness.model.state
            harness.shell.yield(event)
            try await eventually { harness.model.state != before }
            await harness.model.send(Data("b".utf8))
            #expect(harness.model.typingRefused == TerminalError.notAttached.localizedDescription)
        }
        #expect(harness.shell.typed == Data("a".utf8))

        harness.shell.yield(.attached)
        try await eventually { harness.model.state == .attached }
        #expect(harness.model.typingRefused == nil)
    }

    @Test func typingTheSessionRefusesIsSaid() async throws {
        let harness = Harness()
        try await harness.open()
        harness.shell.refuse(.inputFull)
        await harness.model.send(Data("a".utf8))
        #expect(harness.model.typingRefused == TerminalError.inputFull.localizedDescription)
        harness.shell.refuse(nil)
        await harness.model.send(Data("a".utf8))
        #expect(harness.model.typingRefused == nil)
    }

    @Test func typingBeforeAnythingOpenedOrAfterItEndedIsRefused() async throws {
        let harness = Harness()
        await harness.model.send(Data("a".utf8))
        #expect(harness.model.typingRefused != nil)
        try await harness.open()
        harness.shell.yield(.ended(.closed(.exited, exitStatus: 0)))
        try await eventually { !harness.model.holdsShell }
        await harness.model.send(Data("a".utf8))
        #expect(harness.model.typingRefused != nil)
    }

    @Test(arguments: [
        (true, false, ["What you typed while away was not sent"]), (false, true, ["Your paste was cut short"]),
        (true, true, ["What you typed while away was not sent", "Your paste was cut short"])
    ])
    func droppedInputIsSaidUntilThePersonHasSeenIt(typed: Bool, restOfPaste: Bool, words: [String]) async throws {
        let harness = Harness()
        try await harness.open()
        harness.shell.yield(.inputDropped(.init(typed: typed, restOfPaste: restOfPaste)))
        harness.shell.yield(.askingFaceID)
        harness.shell.yield(.attached)
        try await eventually { !harness.model.inputDropped.isEmpty && harness.model.state == .attached }
        #expect(harness.model.inputDropped == words)
        // Typing on does not take it away before it was read.
        await harness.model.send(Data("a".utf8))
        #expect(harness.model.inputDropped == words)
        harness.model.dismissInputDropped()
        #expect(harness.model.inputDropped.isEmpty)
    }

    @Test func aSecondDropDoesNotHideTheFirst() async throws {
        let harness = Harness()
        try await harness.open()
        harness.shell.yield(.inputDropped(.init(typed: false, restOfPaste: true)))
        harness.shell.yield(.inputDropped(.init(typed: true, restOfPaste: false)))
        try await eventually { harness.model.inputDropped.count == 2 }
    }

    @Test func theSurfaceIsToldWhichOutputIsAReplay() async throws {
        let harness = Harness()
        try await harness.open()
        harness.shell.print("old", isReplay: true)
        harness.shell.print("new")
        try await eventually { harness.shell.drawn.count == 2 }
        #expect(await harness.surface.replayed == "old")
        #expect(await harness.surface.text == "oldnew")
    }

    // MARK: - Prompts need a screen

    @Test func aSessionAloneWithNoScreenAsksNoFaceID() async throws {
        let harness = Harness()
        try await harness.attach()
        harness.model.hide()
        await harness.shell.askToAttach()
        #expect(harness.key.signatures == 0)

        harness.model.show(isActive: true)
        try await eventually { harness.shell.reattached == 1 }
    }

    @Test func anInactiveAppAsksNothingUntilItIsActive() async throws {
        let harness = Harness()
        try await harness.attach(isActive: false)
        await harness.shell.askToAttach()
        try await eventually { if case .faceIDFailed = harness.model.state { true } else { false } }
        #expect(harness.key.signatures == 0)
        harness.model.setActive(true)
        try await eventually { harness.shell.reattached == 1 }
    }

    @Test func leavingTheAppTakesFaceIDDown() async throws {
        let harness = Harness()
        try await harness.attach()
        harness.key.wait(true)
        let asking = Task { await harness.shell.askToAttach() }
        try await eventually { harness.key.signatures == 1 }
        harness.model.setActive(false)
        harness.model.appWentToBackground()
        await asking.value
        try await eventually { if case .faceIDFailed = harness.model.state { true } else { false } }
        #expect(harness.shell.reattached == 0)
        harness.model.setActive(true)
        try await eventually { harness.shell.reattached == 1 }
    }

    @Test func faceIDsOwnSheetMakingTheAppInactiveTakesNothingDown() async throws {
        let harness = Harness()
        try await harness.attach()
        harness.key.wait(true)
        let asking = Task { await harness.shell.askToAttach() }
        try await eventually { harness.key.signatures == 1 }
        harness.model.setActive(false)
        try await Task.sleep(for: .milliseconds(50))
        #expect(harness.model.state == .askingFaceID)
        harness.model.hide()
        await asking.value
    }

    // MARK: - Coming and going

    @Test func leavingAndComingBackDrawsEachByteOnceInOrder() async throws {
        let harness = Harness(surface: FakeSurface(firstTakes: .milliseconds(300)))
        try await harness.open()
        for text in ["a", "b", "c", "d"] { harness.shell.print(text) }
        try await Task.sleep(for: .milliseconds(20))
        harness.model.hide()
        harness.model.show(isActive: true)
        harness.shell.print("e")
        try await eventually { harness.shell.drawn.count == 5 }
        #expect(await harness.surface.text == "abcde")
        #expect(harness.shell.drawn == [1, 2, 3, 4, 5])
    }

    @Test func comingBackSaysHowLongItWasAndWhetherOutputWasLost() async throws {
        let harness = Harness()
        try await harness.open()
        #expect(harness.model.banner == nil)
        harness.model.setActive(false)
        harness.model.appWentToBackground()
        harness.time += 180
        harness.model.setActive(true)
        harness.shell.yield(.reattaching)
        harness.shell.yield(.attached)
        try await eventually { harness.model.banner == .back(minutes: 3) }

        harness.model.appWentToBackground()
        harness.shell.yield(.lost(7))
        harness.shell.yield(.attached)
        try await eventually { harness.model.banner == .outputLost }
        #expect(await harness.surface.losses == 1)
    }

    @Test(arguments: [
        (2.0, nil as TerminalScreenModel.Banner?), (59.9, nil), (60.0, .back(minutes: 1)), (125.0, .back(minutes: 2))
    ])
    func aTripAwayIsSaidFromAMinuteOn(_ seconds: Double, _ banner: TerminalScreenModel.Banner?) async throws {
        let harness = Harness()
        try await harness.open()
        harness.model.setActive(false)
        harness.model.appWentToBackground()
        harness.time += seconds
        harness.model.setActive(true)
        try await eventually { harness.model.state == .attached }
        #expect(harness.model.banner == banner)
        #expect(harness.shell.returns == 1)
    }

    @Test func missedOutputIsSaidHoweverShortTheTrip() async throws {
        let harness = Harness()
        try await harness.open()
        harness.model.setActive(false)
        harness.model.appWentToBackground()
        harness.time += 2
        harness.shell.yield(.lost(7))
        harness.model.setActive(true)
        try await eventually { harness.model.state == .attached && harness.model.banner == .outputLost }
    }

    /// The link outlived a short trip away, and dropped long after it.
    @Test func aDropLongAfterComingBackIsNotSaidToBeATripAway() async throws {
        let harness = Harness()
        try await harness.open()
        harness.model.setActive(false)
        harness.model.appWentToBackground()
        harness.time += 5
        harness.model.setActive(true)
        try await eventually { harness.model.state == .attached }
        harness.time += 1800
        harness.shell.yield(.reattaching)
        harness.shell.yield(.attached)
        try await eventually { harness.model.state == .attached }
        harness.shell.print("x")
        try await eventually { harness.shell.drawn == [1] }
        #expect(harness.model.banner == nil)
    }

    @Test func endingIsAskedOfTheHostAndShownOnce() async throws {
        let harness = Harness()
        try await harness.open()
        #expect(await harness.model.end() == nil)
        #expect(harness.shell.closed == 1)
        harness.shell.yield(.ended(.closed(.closed)))
        try await eventually { if case .ended = harness.model.state { true } else { false } }
        #expect(!harness.model.holdsShell)
    }

    @Test(arguments: [
        (TerminalSession.Ending.closed(.exited, exitStatus: 0), "You typed exit", true),
        (.closed(.exited, exitStatus: 3), "exit code 3", true),
        (.closed(.closed), "You ended it", true),
        (.closed(.stopped), "on Studio Mac or from another of your devices", true),
        (.closed(.revoked), "Terminal was turned off for this iPhone", false),
        (.closed(.awayTooLong), "You were away more than 10 minutes", true),
        (.closed(.hostQuit), "Wiffletree’s host on Studio Mac stopped or restarted", true),
        (.closed(.takenOver), "The shell is still running", true),
        (.closed(.unknown), "The terminal ended", true),
        (.connectionStopped(.closed), "keeps running for up to 10 minutes", true)
    ])
    func everyEndingIsSaidInWords(_ ending: TerminalSession.Ending, _ words: String, _ canOpen: Bool) {
        let said = TerminalEndingWords(ending, hostName: "Studio Mac", at: Date(timeIntervalSince1970: 0))
        #expect(said.detail.contains(words))
        #expect((said.next != .none) == canOpen)
    }

    /// Only what an ended shell's own programs could outlive is said of them.
    @Test(arguments: [TerminalEndReason.stopped, .revoked, .awayTooLong, .closed])
    func endingsTheHostMadeSayThatSomeProgramsMayGoOn(_ reason: TerminalEndReason) {
        let said = TerminalEndingWords(.closed(reason), hostName: "Studio Mac", at: .now)
        #expect(said.detail.contains("may still be running"))
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct TerminalAppSecrecyTests {
    private func printed(_ value: Any) -> String {
        var dumped = ""
        dump(value, to: &dumped)
        return "\(value) \(String(reflecting: value)) \(dumped)"
    }

    @Test func theEnclaveKeyPrintsNoHandle() throws {
        let handle = Data("handle-of-the-enclave-key".utf8)
        let fields: [String: Any] = ["handle": handle, "publicKey": DeviceKey().publicKey, "faces": Data("faces-hash".utf8)]
        let stored = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
        let printed = printed(try PropertyListDecoder().decode(EnclaveKey.self, from: stored))
        // `dump` lists bytes one to a line.
        let lines = printed.split(separator: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " -")) }.joined(separator: ",")
        #expect(!lines.contains(handle.prefix(6).map(String.init).joined(separator: ",")))
        #expect(!printed.contains("handle-of") && !printed.contains("faces-hash") && !printed.contains(handle.base64EncodedString()))
    }

    @Test func theScreenAndTheHostTerminalPrintNothingTheyHold() async throws {
        let harness = Harness()
        try await harness.open()
        harness.shell.print("hunter2")
        try await eventually { harness.shell.drawn == [7] }
        let terminal = HostTerminal(
            hostID: harness.hostID, hostName: "Studio Mac", host: harness.host, keyring: harness.keyring,
            memory: TerminalMemory(UserDefaults(suiteName: "tests.\(UUID())")!), deviceID: { nil }, makeSurface: { FakeSurface() })
        _ = await terminal.setUp(scanned: "code")
        await terminal.refresh()
        #expect(terminal.setup == .waiting(hasOurKey: true))
        _ = terminal.openScreen()
        #expect(!printed(harness.model).contains("hunter2"))
        #expect(!printed(terminal).contains(harness.key.id.hex))
        #expect(Mirror(reflecting: terminal).children.isEmpty)
    }
}

/// On the test app's own scene, with notifications posted as UIKit posts them.
@MainActor
struct PrivacyCoverTests {
    private func scene() throws -> UIWindowScene {
        try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    }

    @Test(arguments: [UIScene.willDeactivateNotification, UIScene.didEnterBackgroundNotification])
    func itIsInPlaceByTheTimeTheSceneIsToldItLeaves(_ leaving: Notification.Name) throws {
        let scene = try scene()
        let center = NotificationCenter()
        let cover = PrivacyCover(title: "Terminal on Studio Mac", scene: scene, notifications: center)
        center.post(name: UIScene.didActivateNotification, object: scene)
        #expect(!cover.isCovering)
        center.post(name: leaving, object: scene)
        #expect(cover.isCovering)
        center.post(name: UIScene.didActivateNotification, object: scene)
        #expect(!cover.isCovering)
    }

    @Test func itIsAboveEveryWindowAndGoesWithItsScreen() throws {
        let scene = try scene()
        let center = NotificationCenter()
        var cover: PrivacyCover? = PrivacyCover(title: "Terminal on Studio Mac", scene: scene, notifications: center)
        center.post(name: UIScene.willDeactivateNotification, object: scene)
        let shown = scene.windows.filter { !$0.isHidden }
        #expect(shown.max { $0.windowLevel < $1.windowLevel }?.windowLevel == .alert + 1)
        #expect(cover?.isCovering == true)
        cover = nil
        #expect(!scene.windows.contains { !$0.isHidden && $0.windowLevel == .alert + 1 })
    }
}
