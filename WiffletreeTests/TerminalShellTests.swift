import SwiftUI
import Testing
import UIKit
@testable import Wiffletree
@testable import WiffletreeKit

/// A terminal open from Home, as the shell around it changes.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct TerminalShellTests {
    @MainActor @Observable
    final class Place {
        var path: [ProjectRoute] = []
        var section = HostShell.Section.projects
        var opened: TerminalScreenModel?
        var chats = 0
    }

    /// Home's stack and the tabs around it, as `HostShell` and `ProjectsTab` have them.
    private struct Shell: View {
        @Bindable var place: Place
        let terminal: HostTerminal

        var body: some View {
            TabView(selection: $place.section) {
                Tab("Projects", systemImage: "square.grid.2x2", value: HostShell.Section.projects) {
                    NavigationStack(path: $place.path) {
                        ScrollView {
                            VStack { Text("Home") }
                                .terminalScreen($place.opened, of: terminal, on: nil)
                        }
                        .navigationDestination(for: ProjectRoute.self) { _ in Text("Chat") }
                    }
                }
                Tab("Inbox", systemImage: "tray", value: HostShell.Section.inbox) { Text("Inbox") }
            }
            .environment(\.chatsOpened, place.chats)
            .environment(\.scenePhase, .active)
        }
    }

    private func eventually(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition(), sourceLocation: sourceLocation)
    }

    @Test(arguments: [HostShell.Section.projects, .inbox])
    func aChatOpenedFromElsewhereLeavesTheTerminal(from section: HostShell.Section) async throws {
        let host = FakeTerminalHost(), keyring = FakeKeyring(), id = DeviceKey().id
        let terminal = HostTerminal(
            hostID: id, hostName: "Studio Mac", host: host, keyring: keyring,
            memory: TerminalMemory(UserDefaults(suiteName: "tests.\(UUID())")!), deviceID: { nil }, makeSurface: { FakeSurface() })
        try keyring.save(keyring.next, for: id)
        let model = try #require(terminal.openScreen())
        let place = Place()
        let rig = try TerminalVouchingTests.Rig()
        rig.show(Shell(place: place, terminal: terminal))
        await rig.settle()
        place.opened = model
        try await eventually { model.holdsShell }
        host.shell.yield(.attached)
        try await eventually { model.state == .attached }
        let root = try #require(rig.window.rootViewController)
        #expect(root.presentedViewController != nil)
        await rig.settle()

        place.section = section
        let bindable = Bindable(place)
        OpenChatAction(path: bindable.path, section: bindable.section, count: bindable.chats)("p")
        for _ in 0..<3 { await rig.settle() }
        #expect(place.path == [.chat(projectID: "p")] && place.section == .projects)
        #expect(place.opened == nil && root.presentedViewController == nil)
        #expect(model.state == .reattaching && model.holdsShell)
        // Away, so no Face ID is asked for it.
        let signatures = keyring.next.signatures
        await host.shell.askToAttach()
        #expect(keyring.next.signatures == signatures)

        // It is the same terminal that opens again, and whoever opens it is let in anew.
        #expect(terminal.openScreen() === model)
        let returns = host.shell.returns
        place.opened = model
        try await eventually { host.shell.returns == returns + 1 && model.state == .attached }
        place.opened = nil
        await rig.settle()
    }

    /// The notice's Try again makes a new connection once the old one stopped for good, so a
    /// terminal, shown or away, ends as it does with any connection that stops, and goes on from there.
    @Test(arguments: [false, true])
    func aNewConnectionIsFollowedFromATerminalShownOrAway(away: Bool) async throws {
        let host = FakeTerminalHost(), keyring = FakeKeyring(), id = DeviceKey().id
        let terminal = HostTerminal(
            hostID: id, hostName: "Studio Mac", host: host, keyring: keyring,
            memory: TerminalMemory(UserDefaults(suiteName: "tests.\(UUID())")!), deviceID: { nil }, makeSurface: { FakeSurface() })
        try keyring.save(keyring.next, for: id)
        let model = try #require(terminal.openScreen())
        model.show(isActive: true)
        try await eventually { model.holdsShell }
        host.shell.yield(.attached)
        try await eventually { model.state == .attached }
        if away {
            model.hide()
            terminal.closedScreen()
            host.shell.setAnew(.nothing)
        }
        host.shell.end(.connectionStopped(.closed))
        // The shell is still there, and another session drives it over the new connection.
        let next = FakeShell(id: "t1")
        host.set { state in
            state.sessions = [("t1", 1)]
            state.shell = next
        }
        if away { try #require(terminal.openScreen()).show(isActive: true) }
        try await eventually { if case .ended(let words) = model.state { words.next == "Try again" } else { false } }
        model.openAnother()
        try await eventually { model.holdsShell }
        #expect(host.calls.contains("attach t1"))
        next.yield(.attached)
        try await eventually { model.state == .attached }
    }

    /// Pairing a Mac again puts a new host in its place, which keeps its one way to terminals.
    @Test func aMacPairedAgainKeepsItsTerminalAndNoOthers() async throws {
        let studio = PairedHost.fake("Studio Mac"), office = PairedHost.fake("Office mini")
        let terminals = Terminals(
            keyring: FakeKeyring(), memory: TerminalMemory(UserDefaults(suiteName: "tests.\(UUID())")!), deviceID: { nil })
        let app = AppModel(.init(
            store: InMemoryPairedHostStore([studio, office]), preferences: Preferences(UserDefaults(suiteName: "tests.\(UUID())")!),
            connect: { host in
                _ = terminals.access(to: host)
                let connection = FakeConnection()
                connection.yield(.connected(address: HostAddress(host: "192.168.1.20"), level: .control, capabilities: ["terminal"]))
                return connection
            },
            demo: { DemoHostConnection() }, pair: { _ in studio }, deviceName: "Test iPhone", removed: { terminals.removed($0) }))
        try await eventually { app.hosts.allSatisfy(\.isConnected) }
        let old = app.hosts[0]
        let merges = HumanMerges(host: old)
        let before = try #require(terminals.terminal(of: old))
        let other = try #require(terminals.terminal(of: app.hosts[1]))
        #expect(before !== other)

        let code = #"{"host_key":"\#(studio.publicKey.base64EncodedString())","host_name":"Studio Mac","addresses":["192.168.1.20"],"port":47821,"secret":"\#(Data(count: 16).base64EncodedString())"}"#
        _ = try await app.pair(try QRPayload(scanned: code))
        try await eventually { app.hosts[0].isConnected }
        merges.host = app.hosts[0]
        #expect(merges.host !== old)
        #expect(terminals.terminal(of: merges.host) === before)
        #expect(terminals.terminal(of: app.hosts[1]) === other)
    }
}
