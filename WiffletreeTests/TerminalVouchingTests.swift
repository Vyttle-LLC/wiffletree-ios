import Observation
import SwiftUI
import Testing
import UIKit
@testable import Wiffletree
import WiffletreeDesignSystem
import WiffletreeKit

/// What the settings section draws when it comes back to view, looked at in the real pixels: the
/// words Allow relies on must never be on screen from a status that is too old.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(2)))
struct TerminalVouchingTests {
    @MainActor
    final class Rig {
        let host = FakeTerminalHost()
        let keyring = FakeKeyring()
        var clock = ContinuousClock.now
        lazy var terminal = HostTerminal(
            hostID: DeviceKey().id, hostName: "Studio Mac", host: host, keyring: keyring,
            memory: TerminalMemory(UserDefaults(suiteName: "tests.\(UUID())")!), deviceID: { nil },
            // A view that is still drawn may outlive the rig.
            elapsed: { [weak self] in self?.clock ?? .now })
        let window: UIWindow

        init() throws {
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            window.overrideUserInterfaceStyle = .light
            window.windowLevel = .normal + 1
        }

        /// A hidden window the scene keeps would keep its views too, whose covers answer the next
        /// test's notifications.
        isolated deinit {
            window.isHidden = true
            window.rootViewController = nil
        }

        func show(_ view: some View, phase: ScenePhase = .active) {
            window.rootViewController = UIHostingController(rootView: view.environment(\.scenePhase, phase))
            window.isHidden = false
            window.layoutIfNeeded()
        }

        /// Scanned and answered `waiting`, so the host vouches.
        func vouch() async {
            _ = await terminal.setUp(scanned: "code")
            #expect(terminal.setup == .waiting(hasOurKey: true))
        }

        /// What is on screen now, without drawing anything anew.
        func pixels() -> [UInt8] {
            let size = CGSize(width: 390, height: 420)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
            }
            var bytes = [UInt8](repeating: 0, count: 390 * 420 * 4)
            let context = CGContext(
                data: &bytes, width: 390, height: 420, bitsPerComponent: 8, bytesPerRow: 390 * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image.cgImage!, in: CGRect(origin: .zero, size: size))
            return bytes
        }

        /// The share of pixels that differ clearly.
        static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
            var different = 0
            for index in stride(from: 0, to: a.count, by: 4) where abs(Int(a[index]) - Int(b[index])) > 40 { different += 1 }
            return Double(different) / Double(a.count / 4)
        }

        /// Every frame drawn from now on, for a while.
        func frames(_ count: Int = 40) async -> [[UInt8]] {
            var frames: [[UInt8]] = []
            for _ in 0..<count {
                CATransaction.flush()
                frames.append(pixels())
                try? await Task.sleep(for: .milliseconds(16))
            }
            return frames
        }

        func settle() async { try? await Task.sleep(for: .milliseconds(700)) }
    }

    @MainActor @Observable
    final class Place {
        var tab = 0
        var path: [Int] = []
        var phase = ScenePhase.active
    }

    private struct Tabs: View {
        @Bindable var place: Place
        let terminal: HostTerminal

        var body: some View {
            TabView(selection: $place.tab) {
                Tab("Settings", systemImage: "gearshape", value: 0) { Settings(place: place, terminal: terminal) }
                Tab("Home", systemImage: "house", value: 1) { Color.gray }
            }
            .environment(\.scenePhase, place.phase)
            .tint(Tidal.accent)
        }
    }

    private struct Settings: View {
        @Bindable var place: Place
        let terminal: HostTerminal

        var body: some View {
            NavigationStack(path: $place.path) {
                TidalList { TerminalSection(terminal: terminal) }
                    .navigationTitle("Studio Mac")
                    .navigationBarTitleDisplayMode(.inline)
                    .navigationDestination(for: Int.self) { _ in Color.gray.navigationTitle("Elsewhere") }
            }
        }
    }

    enum Trip: CaseIterable { case tab, push, suspension, homeRefresh }

    /// Away while the status grows old, and back: no frame looks like the one that vouched.
    @Test(arguments: Trip.allCases)
    func noFrameVouchesFromAnOldStatus(_ trip: Trip) async throws {
        let rig = try Rig()
        defer { rig.window.isHidden = true }
        await rig.vouch()
        let place = Place()
        rig.show(Tabs(place: place, terminal: rig.terminal))
        await rig.settle()
        let vouching = rig.pixels()
        try #require(rig.terminal.setup == .waiting(hasOurKey: true))

        switch trip {
        case .tab, .homeRefresh: place.tab = 1
        case .push: place.path = [1]
        case .suspension: place.phase = .background
        }
        await rig.settle()
        if trip == .homeRefresh {
            rig.clock += .seconds(60)
            await rig.terminal.refresh()
        }
        // From here the host does not answer, so nothing but age can change the words.
        rig.host.set { $0.offline = true }
        rig.clock += .milliseconds(4501)
        let before = rig.terminal.setup
        switch trip {
        case .tab, .homeRefresh: place.tab = 0
        case .push: place.path = []
        case .suspension: place.phase = .active
        }
        let frames = await rig.frames()
        #expect(before == .unknown)
        let closest = frames.map { Rig.difference($0, vouching) }.min() ?? 0
        #expect(closest > 0.002, "a frame looked like the vouching one: \(closest)")
    }

    /// The other way round, so the test above can tell: back in time, the words are shown.
    @Test(arguments: Trip.allCases)
    func aFrameVouchesFromAFreshStatus(_ trip: Trip) async throws {
        let rig = try Rig()
        defer { rig.window.isHidden = true }
        await rig.vouch()
        let place = Place()
        rig.show(Tabs(place: place, terminal: rig.terminal))
        await rig.settle()
        let vouching = rig.pixels()
        switch trip {
        case .tab, .homeRefresh: place.tab = 1
        case .push: place.path = [1]
        case .suspension: place.phase = .background
        }
        await rig.settle()
        switch trip {
        case .tab, .homeRefresh: place.tab = 0
        case .push: place.path = []
        case .suspension: place.phase = .active
        }
        await rig.settle()
        await rig.settle()
        #expect(Rig.difference(rig.pixels(), vouching) < 0.002)
    }

    /// Drawn while the app is not active, it would be what the app switcher keeps.
    @Test func itDoesNotVouchWhileTheAppIsNotActive() async throws {
        let rig = try Rig()
        defer { rig.window.isHidden = true }
        await rig.vouch()
        let place = Place()
        rig.show(Tabs(place: place, terminal: rig.terminal))
        await rig.settle()
        let vouching = rig.pixels()
        place.phase = .inactive
        await rig.settle()
        #expect(Rig.difference(rig.pixels(), vouching) > 0.002)
    }
}

/// The screens that show a terminal's output, the host's code or the words Allow relies on put
/// the cover in place themselves.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct CoveredScreenTests {
    private func covers(_ view: some View) async throws -> (covered: Bool, uncovered: Bool) {
        let rig = try TerminalVouchingTests.Rig()
        rig.show(view)
        await rig.settle()
        let scene = try #require(rig.window.windowScene)
        NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: scene)
        let covered = Self.covers(in: scene)
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: scene)
        let uncovered = !Self.covers(in: scene)
        rig.window.rootViewController = nil
        rig.window.isHidden = true
        await rig.settle()
        return (covered, uncovered)
    }

    static func covers(in scene: UIWindowScene) -> Bool {
        scene.windows.contains { !$0.isHidden && $0.windowLevel == .alert + 1 }
    }

    private func terminal(_ host: FakeTerminalHost = FakeTerminalHost(), _ keyring: FakeKeyring = FakeKeyring()) -> HostTerminal {
        HostTerminal(
            hostID: DeviceKey().id, hostName: "Studio Mac", host: host, keyring: keyring,
            memory: TerminalMemory(UserDefaults(suiteName: "tests.\(UUID())")!), deviceID: { nil }, makeSurface: { FakeSurface() })
    }

    @Test func theTerminalScreenIsCovered() async throws {
        let terminal = terminal()
        let model = try #require(terminal.openScreen())
        let (covered, uncovered) = try await covers(TerminalScreen(model: model))
        #expect(covered && uncovered)
    }

    @Test func theSetupSheetIsCovered() async throws {
        let (covered, uncovered) = try await covers(TerminalSetupView(terminal: terminal()))
        #expect(covered && uncovered)
    }

    @Test func theSectionIsCoveredOnlyWhileItVouches() async throws {
        let off = terminal()
        await off.refresh()
        #expect(try await covers(TidalList { TerminalSection(terminal: off) }).covered == false)
        let waiting = terminal()
        _ = await waiting.setUp(scanned: "code")
        let (covered, uncovered) = try await covers(TidalList { TerminalSection(terminal: waiting) })
        #expect(covered && uncovered)
    }

    /// A screen that goes while the app is away must not take the cover off what is under it.
    @Test func aCoverStaysUntilTheSceneIsActiveWhenItsViewGoes() async throws {
        let rig = try TerminalVouchingTests.Rig()
        rig.show(TerminalSetupView(terminal: terminal()))
        await rig.settle()
        let scene = try #require(rig.window.windowScene)
        NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: scene)
        rig.window.rootViewController = UIViewController()
        rig.window.layoutIfNeeded()
        await rig.settle()
        #expect(Self.covers(in: scene))
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: scene)
        #expect(!Self.covers(in: scene))
        rig.window.isHidden = true
    }
}
