import SwiftUI
import Testing
import UIKit
import WiffletreeDesignSystem
import WiffletreeKit
@testable import Wiffletree

/// Pictures of every Face ID for Control screen, light and dark, from made-up data, for the person
/// who approves the words. Runs only when `FACEID_PICTURES` names a folder:
/// `TEST_RUNNER_FACEID_PICTURES=/tmp/pictures xcodebuild test -only-testing:WiffletreeTests/FaceIDPictures …`
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["FACEID_PICTURES"] != nil), .serialized, .timeLimit(.minutes(4)))
struct FaceIDPictures {
    private let folder = URL(filePath: ProcessInfo.processInfo.environment["FACEID_PICTURES"] ?? "/tmp")
    private let bench = PictureBench()

    @Test func settingUp() async throws {
        try await shoot("p01-settings-before-setting-up", bench.hostSettings(try faceIDStatus(required: false, standing: "no_key", codeMade: false)))
        try await shoot("p02-what-it-means", NavigationStack { FaceIDSetupContent(flow: bench.setupFlow(), done: {}) })
        for (name, setup, status) in try bench.waitingStates() {
            let flow = try await bench.waitingFlow(setup, status)
            try await shoot(name, NavigationStack { FaceIDSetupContent(flow: flow, done: {}) })
        }
        for (name, required) in [("p03c-allowed-not-required", false), ("p03e-allowed-required", true)] {
            let flow = try await bench.allowedFlow(required: required)
            try await shoot(name, NavigationStack { FaceIDSetupContent(flow: flow, done: {}) })
        }
        try await shoot("p03d-the-scan-didnt-do-it", strips(bench.scanFailures()))
    }

    @Test func faceIDScreens() async throws {
        let key = bench.key
        let screens: [(String, ControlStatus)] = [
            ("p13a-set-up-not-required", try faceIDStatus(required: false, key: key)),
            ("p13-set-up-required", try faceIDStatus(required: true, key: key, endsInMs: 170_000)),
            ("p13b-no-recovery-code", try faceIDStatus(required: true, key: key, codeMade: false)),
            ("p13g-no-code-not-required", try faceIDStatus(required: false, key: key, codeMade: false)),
            ("p13c-not-required-for-this-iphone", try faceIDStatus(standing: "not_required")),
            ("p13d-required-no-key", try faceIDStatus(required: true, standing: "no_key", codeMade: false)),
        ]
        for (name, status) in screens {
            let control = try await bench.control(status)
            try await shoot(name, NavigationStack { FaceIDScreen(control: control, terminal: "Off") })
        }
        let silent = try await bench.control(nil)
        try await shoot("p13e-the-mac-doesnt-answer", NavigationStack { FaceIDScreen(control: silent) })
        let lost = try await bench.control(try faceIDStatus(key: DeviceKey().id))
        try await shoot("p13f-the-key-no-longer-works", NavigationStack { FaceIDScreen(control: lost) })
        try await shoot("pf2-forgetting-didnt-go-as-asked", strips(bench.forgetLines()))
        try await shoot("p01b-settings-row-required", bench.hostSettings(try faceIDStatus(required: true, key: key, codeMade: false)))
    }

    @Test func recovery() async throws {
        let control = try await bench.control(try faceIDStatus(key: DeviceKey().id))
        try await shoot("p10-a-new-face", LostKeySheet(control: control))
        let noCode = try await bench.control(try faceIDStatus(key: DeviceKey().id, codeMade: false))
        try await shoot("p10a-a-new-face-no-code", LostKeySheet(control: noCode))
        try await shoot("p10b-typing-the-code", NavigationStack {
            RecoveryContent(flow: RecoveryFlow(control: control), scan: {}, close: {}, code: "7QK4-M2XD-9TVB-R0HC\nW3NE-6YPA-ZG")
        })
        try await shoot("p10c-the-code-isnt-taken", strips(bench.recoveryLines()))
        let unconfirmed = try await bench.unconfirmedRecovery()
        try await shoot("p10d-no-answer", NavigationStack { RecoveryContent(flow: unconfirmed, scan: {}, close: {}) })
        try await shoot("p10f-it-worked", NavigationStack { RecoveredView(hostName: "Studio Mac", destroyed: {}) })
    }

    @Test func promptLinesNotesAndWarnings() async throws {
        try await shoot("p07b-each-way-it-fails", strips(bench.promptLines()))
        try await shoot("p15-notes-in-the-inbox", bench.notes(["recovered", "key_allowed", "exempted", "required_off"]))
        try await shoot("p15b-notes-scrolled", bench.notes(["switch_lost", "not_allowed", "not_saved"]))
        let at: Int64 = 1_796_073_240_000
        let warnings: [(String, [SwitchWarning])] = [
            ("w1", [.off(wasOnAt: at)]), ("w2", [.olderOrDifferent(seenAt: at)]), ("w3", [.notOffered(wasOnAt: at)]),
            ("w4-two-at-once", [.off(wasOnAt: at), .olderOrDifferent(seenAt: at)]),
        ]
        for (name, list) in warnings {
            try await shoot("\(name)-in-settings", bench.hostSettings(try faceIDStatus(required: false, key: bench.key), warnings: list))
            try await shoot("\(name)c-above-a-conversation", try await bench.chat(warnings: list))
        }
        try await shoot(
            "w1c-above-a-conversation-largest-text", try await bench.chat(warnings: [.off(wasOnAt: at), .olderOrDifferent(seenAt: at)]),
            size: .accessibility5)
    }

    // MARK: - Drawing

    private func strips(_ lines: [(String, FaceIDLine)]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, entry in
                    Text(verbatim: entry.0).font(.caption).foregroundStyle(Tidal.subtle)
                    FaceIDLineView(line: entry.1) { _ in }
                }
            }
            .padding(16)
        }
        .background(Tidal.base)
    }

    private func shoot(_ name: String, _ view: some View, size: DynamicTypeSize = .large) async throws {
        for (style, suffix) in [(UIUserInterfaceStyle.light, "light"), (.dark, "dark")] {
            let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
            window.overrideUserInterfaceStyle = style
            window.rootViewController = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size).tint(Tidal.accent))
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(900))
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try #require(image.pngData()).write(to: folder.appending(path: "\(name)-\(suffix).png"))
            window.isHidden = true
        }
    }
}

/// Made-up hosts and states for the pictures. Nothing here is anyone's real setup.
@MainActor
private final class PictureBench {
    let key = DeviceKey().id
    private let terminals = Terminals(keyring: FakeKeyring(), memory: TerminalMemory(UserDefaults(suiteName: "pictures.\(UUID())")!), deviceID: { nil })

    func control(_ status: ControlStatus?, warnings: [SwitchWarning] = []) async throws -> HostControl {
        let service = FakeControlService()
        service.change { $0.status = status.map { .success($0) } ?? .failure(.timedOut) }
        let keys = FakeKeysHere()
        keys.state.withLock { $0.keys = [key] }
        let kept = FakeWarnings()
        kept.kept.withLock { $0 = warnings }
        let control = HostControl(
            hostID: DeviceKey().id, hostName: "Studio Mac", service: service, keys: keys, records: kept,
            memory: RecoveryMemory(UserDefaults(suiteName: "pictures.\(UUID())")!))
        await control.refresh()
        return control
    }

    func hostSettings(_ status: ControlStatus, warnings: [SwitchWarning] = []) async throws -> some View {
        let control = try await control(status, warnings: warnings)
        let studio = PairedHost.fake("Studio Mac", addresses: ["studio.local"])
        let connection = FakeConnection()
        let host = LiveHost(id: .paired(studio.id), paired: studio, lastSeen: nil, connect: { connection }, control: control)
        connection.yield(.connected(address: HostAddress(host: "studio.local"), level: .control, capabilities: ["control-check"]))
        let app = AppModel(.init(
            store: InMemoryPairedHostStore([]), preferences: Preferences(UserDefaults(suiteName: "pictures.\(UUID())")!),
            connect: { _ in FakeConnection() }, demo: { DemoHostConnection() }, pair: { _ in studio }, deviceName: "iPhone"))
        let terminals = terminals
        return NavigationStack { HostDetailView(host: host, terminals: terminals) }.environment(app)
    }

    func chat(warnings: [SwitchWarning]) async throws -> some View {
        let control = try await control(try faceIDStatus(required: false, key: key), warnings: warnings)
        let studio = PairedHost.fake("Studio Mac", addresses: ["studio.local"])
        var options = DemoHostConnection.Options()
        options.sleep = { _ in }
        let host = LiveHost(id: .paired(studio.id), paired: studio, lastSeen: nil, connect: { DemoHostConnection(options: options) }, control: control)
        return NavigationStack { ProjectChatView(projectID: "demo-tide-alerts") }.environment(host)
    }

    func notes(_ kinds: [String]) throws -> some View {
        let names = ["recovered": "Robin's iPhone", "key_allowed": "Robin's iPhone", "exempted": "MacBook Air", "not_allowed": "Old iPhone", "not_saved": "Robin's iPhone"]
        let notes = try kinds.enumerated().map { index, kind in
            let json = #"{"id": "n\#(index)", "kind": "\#(kind)", "device_name": "\#(names[kind] ?? "")", "short_id": "\#(names[kind] == nil ? "" : "6d23aaa2")", "at": 1796073240000}"#
            return try HostJSONForTests.controlDecoder.decode(ControlNote.self, from: Data(json.utf8))
        }
        return NavigationStack {
            List { ControlNotesSection(notes: notes, hostName: "Studio Mac") }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(Tidal.base)
                .navigationTitle("Inbox")
        }
    }

    func setupFlow() -> FaceIDSetupFlow {
        FaceIDSetupFlow(control: HostControl(
            hostID: key, hostName: "Studio Mac", service: FakeControlService(), keys: FakeKeysHere(), records: FakeWarnings(),
            memory: RecoveryMemory(UserDefaults(suiteName: "pictures.\(UUID())")!)))
    }

    func waitingStates() throws -> [(String, ControlSetup, ControlStatus?)] {
        let sent = ContinuousClock.now - .seconds(1)
        return [
            ("p03-the-mac-has-its-key", ControlSetup(keyID: key, codeWasUsed: false, sentAt: sent), try faceIDStatus(standing: "no_key", pending: key)),
            ("p03b-1-already-used", ControlSetup(keyID: key, codeWasUsed: true, sentAt: sent), try faceIDStatus(standing: "no_key", pending: DeviceKey().id)),
            ("p03b-2-another-key-waits", ControlSetup(keyID: key, codeWasUsed: false, sentAt: sent), try faceIDStatus(standing: "no_key", pending: DeviceKey().id)),
            ("p03b-3-the-request-ended", ControlSetup(keyID: key, codeWasUsed: false, sentAt: sent), try faceIDStatus(standing: "no_key")),
            ("p03b-4-no-answer", ControlSetup(keyID: key, codeWasUsed: false, sentAt: sent), nil),
        ]
    }

    func waitingFlow(_ setup: ControlSetup, _ status: ControlStatus?) async throws -> FaceIDSetupFlow {
        let service = FakeControlService()
        service.change {
            $0.setUp = .success(setup)
            $0.status = status.map { .success($0) }
        }
        let flow = FaceIDSetupFlow(control: HostControl(
            hostID: key, hostName: "Studio Mac", service: service, keys: FakeKeysHere(), records: FakeWarnings(),
            memory: RecoveryMemory(UserDefaults(suiteName: "pictures.\(UUID())")!)))
        flow.scan()
        flow.scanned("{}")
        for _ in 0..<100 where flow.step != .waiting || (status != nil && flow.vouch == .unknown) {
            try await Task.sleep(for: .milliseconds(20))
        }
        return flow
    }

    func allowedFlow(required: Bool) async throws -> FaceIDSetupFlow {
        let service = FakeControlService()
        service.change {
            $0.setUp = .success(ControlSetup(keyID: self.key, codeWasUsed: false, sentAt: .now - .seconds(1)))
            $0.status = .success(try! faceIDStatus(required: required, key: self.key, codeMade: false))
        }
        let keys = FakeKeysHere()
        keys.state.withLock { $0.keys = [key] }
        let flow = FaceIDSetupFlow(control: HostControl(
            hostID: key, hostName: "Studio Mac", service: service, keys: keys, records: FakeWarnings(),
            memory: RecoveryMemory(UserDefaults(suiteName: "pictures.\(UUID())")!)))
        flow.scan()
        flow.scanned("{}")
        for _ in 0..<100 where flow.offersCancel {
            try await Task.sleep(for: .milliseconds(20))
        }
        return flow
    }

    func unconfirmedRecovery() async throws -> RecoveryFlow {
        let service = FakeControlService()
        service.change { $0.recovery = .success(.unconfirmed(self.key)) }
        let flow = RecoveryFlow(control: HostControl(
            hostID: key, hostName: "Studio Mac", service: service, keys: FakeKeysHere(), records: FakeWarnings(),
            memory: RecoveryMemory(UserDefaults(suiteName: "pictures.\(UUID())")!)))
        flow.continue(with: "made up")
        for _ in 0..<100 where flow.step == .working || flow.step == .typing {
            try await Task.sleep(for: .milliseconds(20))
        }
        return flow
    }

    func scanFailures() -> [(String, FaceIDLine)] {
        let host = "Studio Mac"
        let cases: [(String, any Error, String)] = [
            ("The code was wrong, used, or past its 2 minutes", ConnectionError.commandFailed("That code no longer works. Show a new one on Studio Mac"), "{}"),
            ("Another Mac's code, or another device's", ControlError.setupCodeForAnotherHost, "{}"),
            ("The code of Terminal", ControlError.notASetupCode, #"{"terminal_secret":"x"}"#),
            ("The try of the face on this iPhone failed", ControlKeyError.notMatched, "{}"),
            ("A change on the Mac was not saved", ConnectionError.commandFailed("Taking access from this device was not saved. Do that again on Studio Mac first"), "{}"),
            ("The Mac refused the key", ConnectionError.commandFailed("Use a new key for Face ID for Control"), "{}"),
            ("The connection closed", ConnectionError.closed, "{}"),
            ("Another change of this key still runs (new)", ControlError.keyChangeRunning, "{}"),
            ("Face ID is off for Wiffletree (new)", ControlKeyError.faceIDUnavailable, "{}"),
        ]
        let lost = [
            ("The reply was lost: until the Mac answers again", FaceIDSetupFlow.lostLine(.unknown)!),
            ("The same, once it answers", FaceIDSetupFlow.lostLine(.ended)!),
        ]
        return cases.map { ($0.0, FaceIDSetupFlow.failure($0.1, scanned: $0.2, host: host)) } + lost
    }

    func forgetLines() -> [(String, FaceIDLine)] {
        [
            ("The Mac refused, in its words", HostControl.forgetFailure(ConnectionError.commandFailed("Face ID is needed for this on Studio Mac"), host: "Studio Mac")),
            ("Cancelled, or the face not recognised", HostControl.forgetFailure(ControlKeyError.cancelled, host: "Studio Mac")),
            ("Another change of this key still runs (new)", HostControl.forgetFailure(ControlError.keyChangeRunning, host: "Studio Mac")),
            ("iOS no longer gives the key (new)", HostControl.forgetFailure(ControlKeyError.lost, host: "Studio Mac")),
            ("Face ID is off for Wiffletree (new)", HostControl.forgetFailure(ControlKeyError.faceIDUnavailable, host: "Studio Mac")),
            ("Locked by iOS (new)", HostControl.forgetFailure(ControlKeyError.lockedOut, host: "Studio Mac")),
            ("The answer was lost", FaceIDLine(
                title: "Studio Mac's answer didn't come", text: "It may have been forgotten. This iPhone keeps its key until it has asked.",
                action: .askNow, icon: .offline)),
        ]
    }

    func recoveryLines() -> [(String, FaceIDLine)] {
        [
            ("Not a code. Nothing is sent", RecoveryFlow.failure(ControlError.notARecoveryCode)),
            ("Refused by the Mac", RecoveryFlow.refusal("That recovery code doesn't work")),
            ("26 characters whose last two bits no code has. Nothing is sent", RecoveryFlow.failure(ControlError.wrongRecoveryCode)),
            ("The face not recognised", RecoveryFlow.failure(ControlKeyError.notMatched)),
            ("Face ID is off for Wiffletree", RecoveryFlow.failure(ControlKeyError.faceIDUnavailable)),
            ("The Mac could not save it", RecoveryFlow.refusal("The store could not be written")),
            ("The Mac refused the new key", RecoveryFlow.refusal("Use a new key for Face ID for Control")),
        ]
    }

    func promptLines() -> [(String, FaceIDLine)] {
        let host = "Studio Mac"
        let cases: [(String, any Error)] = [
            ("Cancelled, or not recognised", ControlKeyError.cancelled),
            ("Interrupted, as by a call", ControlKeyError.interrupted),
            ("Face ID is off for Wiffletree in iOS", ControlKeyError.faceIDUnavailable),
            ("Locked by iOS", ControlKeyError.lockedOut),
            ("Checked, and the Mac asks again", ConnectionError.refused("Face ID is needed for this on Studio Mac", .faceIDNeeded)),
            ("No key in force at the Mac", ConnectionError.refused("Studio Mac needs Face ID for this, and this device isn't set up for it. Set it up on Studio Mac", .faceIDNotSetUp)),
            ("Another change of this key still runs (new)", ControlError.keyChangeRunning),
            ("In the Inbox, with words", ControlKeyError.cancelled),
        ]
        return cases.enumerated().compactMap { index, entry in
            let ask: FaceIDAsk = index == cases.count - 1 ? .answer(hasWords: true) : .message
            return FaceIDLine(failure: entry.1, ask: ask, host: host).map { (entry.0, $0) }
        } + [("An approval's answer was lost", FaceIDLine(
            title: "\(host)'s answer didn't come", text: "It may have been approved. Reading the item again before you decide.", icon: .offline)),
            ("A denial's answer was lost (new)", FaceIDLine(
                title: "\(host)'s answer didn't come", text: "It may have been denied. Reading the item again before you decide.", icon: .offline))]
    }
}
