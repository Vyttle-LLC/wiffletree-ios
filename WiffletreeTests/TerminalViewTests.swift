import GhosttyTerminal
import SwiftUI
import Testing
import UIKit
@testable import Wiffletree
@testable import WiffletreeKit

@MainActor
private func eventually(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    #expect(condition(), sourceLocation: sourceLocation)
}

/// A screen attached to a shell, on a surface the test looks into.
@MainActor
private final class Harness {
    let hostID = DeviceKey().id
    let host = FakeTerminalHost()
    let keyring = FakeKeyring()
    let gate = TerminalPromptGate()
    var fakes: [FakeSurface] = []
    let makesReal: Bool
    lazy var model = TerminalScreenModel(
        hostName: "Studio Mac", host: host,
        signer: FaceIDSigner(keyring: keyring, host: hostID, hostName: "Studio Mac", gate: gate), gate: gate,
        makeSurface: { [weak self] in
            guard let self, !makesReal else { return EngineSurface() }
            fakes.append(FakeSurface())
            return fakes.last!
        })

    var fake: FakeSurface { fakes.last! }
    var shell: FakeShell { host.shell }
    var asked: [TerminalRequest] { fake.asked.map(\.request) }

    init(real: Bool = false) {
        makesReal = real
        try! keyring.save(keyring.next, for: hostID)
    }

    func open() async throws {
        model.show(isActive: true)
        try await eventually { self.model.holdsShell }
        shell.yield(.attached)
        try await eventually { self.model.state == .attached }
    }

    func detach(_ event: TerminalSession.Event = .reattaching) async throws {
        shell.yield(event)
        try await eventually { self.model.state != .attached }
    }

    func attach() async throws {
        shell.yield(.attached)
        try await eventually { self.model.state == .attached }
    }

    var real: EngineSurface { model.surface as! EngineSurface }
    func view(_ size: CGSize = CGSize(width: 390, height: 400)) -> TerminalView {
        let view = TerminalView(model: model, surface: real)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        return view
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct TerminalModelTests {
    // MARK: - Typing

    @Test func whatTheEngineMakesOfTypingIsSentInOrder() async throws {
        let harness = Harness(real: true)
        try await harness.open()
        for letter in "echo hi" { harness.model.keys.type(String(letter)) }
        harness.model.keys.press(.enter)
        try await eventually { harness.shell.typed == Data("echo hi\r".utf8) }
    }

    @Test(arguments: [TerminalSession.Event.reattaching, .askingFaceID, .paused(.faceIDNeeded), .ended(.closed(.exited, exitStatus: 0))])
    func typingWhileNotAttachedIsRefusedAndSaid(_ event: TerminalSession.Event) async throws {
        let harness = Harness()
        try await harness.open()
        try await harness.detach(event)
        harness.model.keys.type("a")
        harness.model.paste("b")
        #expect(harness.asked.isEmpty)
        #expect(harness.model.typingRefused == WiffletreeKit.TerminalError.notAttached.localizedDescription)
    }

    @Test func whatWasTypedBeforeACutIsNotSentAfterIt() async throws {
        let harness = Harness()
        try await harness.open()
        harness.model.keys.type("a")
        let era = try #require(harness.fake.asked.last?.era)
        let forgets = harness.fake.forgets
        try await harness.detach(.askingFaceID)
        #expect(harness.fake.forgets == forgets + 1)
        try await harness.attach()
        // The engine comes back with it only now.
        await harness.fake.onOutcome?(.input(Data("secret".utf8)), era)
        await harness.fake.onOutcome?(.confirmPaste("secret"), era)
        await harness.fake.onOutcome?(.link("https://example.com"), era)
        #expect(harness.shell.typed.isEmpty && harness.model.pasteToConfirm == nil && harness.model.link == nil)
        harness.model.keys.type("b")
        await harness.fake.onOutcome?(.input(Data("b".utf8)), try #require(harness.fake.asked.last?.era))
        #expect(harness.shell.typed == Data("b".utf8))
    }

    @Test func anEngineThatTakesNoMoreIsSaid() async throws {
        let harness = Harness()
        try await harness.open()
        harness.fake.takesRequests = false
        harness.model.keys.type("a")
        #expect(harness.model.typingRefused?.contains("not sent") == true)
    }

    // MARK: - Coming back

    @Test(arguments: [false, true])
    func comingBackAttachesAnewEachTime(closed: Bool) async throws {
        let harness = Harness()
        try await harness.open()
        for time in 1...2 {
            if closed { harness.model.hide() } else {
                harness.model.setActive(false)
                harness.model.appWentToBackground()
            }
            #expect(harness.model.state == .reattaching)
            if closed { harness.model.show(isActive: true) } else { harness.model.setActive(true) }
            try await eventually { harness.model.state == .attached }
            #expect(harness.shell.returns == time)
        }
    }

    /// Events from before say nothing of who came back, and an inactive app asks no one.
    @Test func nothingUnreadLetsAnyoneIn() async throws {
        let harness = Harness()
        try await harness.open()
        harness.model.hide()
        harness.shell.setAnew(.nothing)
        harness.shell.yield(.attached)
        harness.model.show(isActive: false)
        harness.shell.yield(.attached)
        try await Task.sleep(for: .milliseconds(50))
        #expect(harness.model.state == .reattaching && harness.shell.returns == 0)
        harness.model.setActive(true)
        try await eventually { harness.shell.returns == 1 }
        harness.shell.yield(.attached)
        try await Task.sleep(for: .milliseconds(50))
        #expect(harness.model.state == .reattaching)
    }

    /// Face ID matched, then they left, and the shell came only once someone was back.
    @Test func aShellThatOpenedForWhoeverLeftIsAttachedToAnew() async throws {
        let harness = Harness()
        let (gate, release) = AsyncStream<Void>.makeStream()
        harness.host.set { $0.openGate = gate }
        harness.model.show(isActive: true)
        try await eventually { harness.keyring.next.signatures == 1 }
        harness.model.hide()
        harness.model.show(isActive: true)
        harness.shell.setAnew(.nothing)
        harness.shell.yield(.attached)
        release.finish()
        try await eventually { harness.shell.returns == 1 }
        #expect(harness.model.state != .attached)
    }

    // MARK: - Pasting

    @Test func aPasteThatNeedsItIsAskedAbout() async throws {
        let harness = Harness(real: true)
        try await harness.open()
        harness.model.paste("a\nb")
        try await eventually { harness.model.pasteToConfirm == "a\nb" }
        #expect(harness.shell.typed.isEmpty)
        harness.model.confirmPaste(false)
        #expect(harness.model.pasteToConfirm == nil)
        harness.model.paste("a\nb")
        try await eventually { harness.model.pasteToConfirm != nil }
        harness.model.confirmPaste(true)
        try await eventually { harness.shell.typed.starts(with: Data("a".utf8)) && harness.shell.typed.count == 3 }
    }

    @Test func aPasteWaitingWhenTypingIsCutOffIsLetGo() async throws {
        let harness = Harness(real: true)
        try await harness.open()
        harness.model.paste("a\nb")
        try await eventually { harness.model.pasteToConfirm != nil }
        try await harness.detach()
        #expect(harness.model.pasteToConfirm == nil)
        try await harness.attach()
        harness.model.confirmPaste(true)
        try await Task.sleep(for: .milliseconds(50))
        #expect(harness.shell.typed.isEmpty)
    }

    @Test func tooLongAPasteIsRefused() async throws {
        let harness = Harness()
        try await harness.open()
        harness.model.paste(String(repeating: "a", count: 1024 * 1024 + 1))
        #expect(harness.asked.isEmpty && harness.model.typingRefused == WiffletreeKit.TerminalError.inputFull.localizedDescription)
    }

    // MARK: - Answers

    @Test func liveOutputIsAnsweredAndAReplayIsNot() async throws {
        let harness = Harness()
        try await harness.open()
        harness.fake.answers = Data("R".utf8)
        harness.shell.print("old", isReplay: true)
        harness.shell.print("new")
        try await eventually { harness.shell.drawn.count == 2 }
        #expect(harness.shell.answers.map(\.bytes) == [Data("R".utf8)] && harness.shell.answers.map(\.offset) == [3])
        #expect(harness.shell.typed.isEmpty)
    }

    @Test func aResizesAnswerGoesAsAnAnswerToWhatWasPrintedLive() async throws {
        let harness = Harness()
        try await harness.open()
        await harness.fake.onAnswer?(Data("R".utf8))
        #expect(harness.shell.answers.isEmpty)
        harness.shell.print("x")
        try await eventually { harness.shell.drawn == [1] }
        await harness.fake.onAnswer?(Data("R".utf8))
        #expect(harness.shell.answers.count == 1 && harness.shell.typed.isEmpty)
        try await harness.detach()
        await harness.fake.onAnswer?(Data("R".utf8))
        #expect(harness.shell.answers.count == 1)
    }

    // MARK: - Restart

    @Test func restartDropsTheEngineAndStartsTheShellOver() async throws {
        let harness = Harness()
        try await harness.open()
        let first = harness.fake
        harness.shell.print("x")
        try await eventually { harness.shell.drawn == [1] }
        harness.model.restart()
        #expect(first.isAbandoned && harness.model.surface === harness.fake && harness.fake !== first)
        try await eventually { harness.shell.startedOver == 1 }
        #expect(harness.model.banner == .restarted && harness.model.holdsShell)
        harness.shell.print("y")
        try await eventually { harness.shell.drawn == [1, 2] }
        #expect(harness.fake.text == "y" && first.text == "x")
        // The old one hears of nothing more.
        harness.model.keys.type("a")
        #expect(first.asked.isEmpty && harness.asked.count == 1)
    }

    /// The reader waits for the engine that does not answer: Restart frees it.
    @Test func restartGetsPastAnEngineThatNeverComesBack() async throws {
        let engine = try await FakeEngine.make()
        let gate = AsyncStream<Void>.makeStream()
        engine.set { $0.feedGate = gate.stream }
        let surfaces = [EngineSurface(make: { _ in engine }), EngineSurface()]
        var made = 0
        let host = FakeTerminalHost(), keyring = FakeKeyring(), prompts = TerminalPromptGate(), id = DeviceKey().id
        try keyring.save(keyring.next, for: id)
        let model = TerminalScreenModel(
            hostName: "Studio Mac", host: host, signer: FaceIDSigner(keyring: keyring, host: id, hostName: "Studio Mac", gate: prompts),
            gate: prompts, makeSurface: {
                made += 1
                return surfaces[made - 1]
            })
        model.show(isActive: true)
        try await eventually { model.holdsShell }
        host.shell.yield(.attached)
        host.shell.print("bad")
        try await eventually { engine.calls.contains("feed") }
        for _ in 0..<20 { surfaces[0].tick() }
        #expect(surfaces[0].isStalled)
        model.restart()
        try await eventually { host.shell.startedOver == 1 }
        host.shell.print("good")
        try await eventually { host.shell.drawn.last == 7 }
        try await eventually { surfaces[1].frame?.screen.rows[0].text.contains("good") == true }
        gate.continuation.finish()
    }

    // MARK: - Size

    @Test func sizesAreToldOnceTheySettle() async throws {
        let harness = Harness()
        try await harness.open()
        for rows in 10...20 { harness.model.resize(to: TerminalSize(cols: 48, rows: rows)) }
        try await eventually { harness.shell.sizes.last == TerminalSize(cols: 48, rows: 20) }
        try await Task.sleep(for: .milliseconds(150))
        #expect(harness.shell.sizes.count { $0.cols == 48 } == 1)
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct TerminalTypingTests {
    private func typed(_ act: (TerminalTyping) -> Void) -> [TerminalRequest] {
        let keys = TerminalTyping()
        var asked: [TerminalRequest] = []
        keys.ask = { asked.append($0) }
        act(keys)
        return asked
    }

    @Test func textReturnTabAndSeveralLines() {
        #expect(typed { $0.type("ab") } == [.text("ab")])
        #expect(typed { $0.type("\n") } == [.key(KeyInput(.enter))])
        #expect(typed { $0.type("\t") } == [.key(KeyInput(.tab))])
        #expect(typed { $0.type("a\nb") } == [.paste("a\nb", confirmed: false)])
        #expect(typed { $0.type("") }.isEmpty)
    }

    @Test func anArmedControlIsForOneKeyAndALockedOneForAll() {
        let control = TerminalTyping.control("c")
        #expect(typed { $0.toggleControl(); $0.type("c"); $0.type("c") } == [.key(control), .text("c")])
        #expect(typed { $0.lockControl(); $0.type("c"); $0.type("C") } == [.key(control), .key(control)])
        #expect(typed { $0.lockControl(); $0.toggleControl(); $0.type("c") } == [.text("c")])
        #expect(typed { $0.toggleControl(); $0.toggleControl(); $0.type("c") } == [.text("c")])
        #expect(typed { $0.toggleControl(); $0.press(.left); $0.press(.left) } == [
            .key(KeyInput(.left, modifiers: .control)), .key(KeyInput(.left))
        ])
    }

    @Test func controlIsForAHardwareKeyboardsKeysToo() throws {
        let left = try #require(HardwareKey(code: .keyboardLeftArrow, flags: [], unmodified: "")).input(.press)
        let held = KeyInput(.left, modifiers: .control)
        #expect(typed { $0.toggleControl(); $0.press(left); $0.press(left) } == [.key(held), .key(left)])
        #expect(typed { $0.lockControl(); $0.press(left); $0.press(left) } == [.key(held), .key(held)])
        // Its repeats are as it was pressed.
        let keys = TerminalTyping()
        keys.toggleControl()
        #expect(keys.press(left) == held && keys.control == .off)
    }

    @Test func controlIsLetGoWithTheTerminal() {
        #expect(typed { $0.lockControl(); $0.letGo(); $0.type("c") } == [.text("c")])
    }

    @Test func aHardwareKeyboardsKeysAreTakenAndItsTextLeftToTheTextSystem() throws {
        func key(_ code: UIKeyboardHIDUsage, _ flags: UIKeyModifierFlags = [], _ text: String = "") -> KeyInput? {
            HardwareKey(code: code, flags: flags, unmodified: text)?.input(.press)
        }
        #expect(key(.keyboardEscape) == KeyInput(.escape))
        #expect(key(.keyboardUpArrow, .shift) == KeyInput(.up, modifiers: .shift))
        #expect(key(.keyboardF5) == KeyInput(.function(5)))
        #expect(key(.keyboardC, .control, "c") == KeyInput(.character("c"), modifiers: .control, text: "c", unshifted: "c"))
        #expect(key(.keyboardA, [], "a") == nil)
        #expect(key(.keyboardE, .alternate, "e") == nil)
        // ⌘ is the app's.
        #expect(key(.keyboardV, .command, "v") == nil && key(.keyboardLeftArrow, .command) == nil)
    }
}

/// The card that shows where a link leads, laid out in a window.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct TerminalLinkCardTests {
    /// With room, and with as little as a keyboard leaves at the largest text.
    @Test(arguments: [DynamicTypeSize.large, .xxxLarge, .accessibility5], [CGFloat(600), 420])
    func theEndOfTheHostIsInSightWithoutScrolling(size: DynamicTypeSize, room: CGFloat) async throws {
        let link = try #require(TerminalLink("https://\(TerminalLinkTests.long)/a/long/path?with=\(String(repeating: "x", count: 900))"))
        let rig = try TerminalVouchingTests.Rig()
        var layouts: [(layout: Text.Layout, frame: CGRect)] = []
        let card = TerminalLinkCard(link: link, open: {}, close: {})
            .overlayPreferenceValue(Text.LayoutKey.self) { anchored in
                GeometryReader { proxy in
                    Color.clear.onChange(of: anchored.map(\.layout), initial: true) { _, _ in
                        layouts = anchored.map { text in
                            let origin = proxy[text.origin]
                            return (text.layout, text.layout.map(\.typographicBounds.rect).reduce(CGRect.null) { $0.union($1) }.offsetBy(dx: origin.x, dy: origin.y))
                        }
                    }
                }
            }
        let height = Box()
        rig.show(
            Color.black.frame(width: 351, height: room)
                .overlay(alignment: .bottom) { card.onGeometryChange(for: CGFloat.self, of: \.size.height) { height.value = $0 } }
                .environment(\.dynamicTypeSize, size))
        await rig.settle()
        let host = try #require(layouts.first)
        #expect(!host.layout.isTruncated && host.layout.count <= 4)
        // Whole, above what scrolls and the way to open it, within the room there is.
        #expect(height.value <= room)
        #expect(host.frame.minY >= 0 && host.frame.maxY <= height.value - 30)
        let font = UIFont.monospacedSystemFont(
            ofSize: UIFont.preferredFont(
                forTextStyle: .footnote, compatibleWith: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))).pointSize,
            weight: .semibold)
        let advance = ("0" as NSString).size(withAttributes: [.font: font]).width
        // Enough of it for the side that says whose it is.
        let shown = host.layout.map { Int(($0.typographicBounds.width / advance).rounded()) }.reduce(0, +)
        #expect(shown >= "…attacker.example".count)
        #expect(layouts.dropFirst().contains { $0.layout.count > 1 })
    }

    private final class Box { var value: CGFloat = 0 }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct TerminalPainterTests {
    enum Look: CaseIterable { case plain, colored, reversed, selected, linked }

    /// Pixels of the first row's `columns` as the painter draws them.
    private func pixels(
        _ text: String, row: Int = 0, columns: Range<Int>, isSelected: Bool = false, resizedTo newColumns: Int? = nil
    ) async throws -> [[UInt8]] {
        var size = Terminal.Size(columns: 10, rows: 3, cellWidth: 24, cellHeight: 48)
        let engine = try await GhosttyEngine(size: size)
        _ = try await engine.feed(Data(text.utf8))
        if isSelected { _ = try await engine.apply(.selectWord(x: 4, y: 4)) }
        if let newColumns {
            _ = try await engine.frame()
            size.columns = newColumns
            _ = try await engine.resize(size)
        }
        let frame = try await engine.frame()
        let painter = TerminalPainter(fontSize: 13, scale: 3)
        let box = painter.rect(row: row, columns: columns)
        let (width, height) = (Int((box.width * 3).rounded()), Int((box.height * 3).rounded()))
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // As UIKit's: from the top left, in points.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 3, y: -3)
        context.translateBy(x: -box.minX, y: -box.minY)
        painter.draw(frame, in: box, cursorFilled: true, context: context)
        return (0..<(width * height)).map { Array(bytes[$0 * 4..<$0 * 4 + 3]) }
    }

    private func ink(_ pixels: [[UInt8]], on paper: [UInt8]) -> Int {
        pixels.count { pixel in zip(pixel, paper).contains { abs(Int($0) - Int($1)) > 60 } }
    }

    /// What each ground is, worked out from the theme and not by the painter: a tint once over it.
    static let red: [UInt8] = [0xFF, 0xA6, 0xB8], screen: [UInt8] = [0x1A, 0x26, 0x2D], text: [UInt8] = [0xF3, 0xF2, 0xED]
    private static func tinted(_ color: [Double], _ alpha: Double) -> [UInt8] {
        zip(color, screen).map { UInt8(($0 * alpha + Double($1) * (1 - alpha)).rounded()) }
    }

    private func isAbout(_ color: [UInt8], _ expected: [UInt8]) -> Bool {
        zip(color, expected).allSatisfy { abs(Int($0) - Int($1)) <= 2 }
    }

    /// Both halves have ink, on this ground and no other: its top corners, where nothing is drawn.
    private func expectWhole(_ left: [[UInt8]], _ right: [[UInt8]], on ground: [UInt8], sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(isAbout(left[0], ground), "left \(left[0]), not \(ground)", sourceLocation: sourceLocation)
        #expect(isAbout(right[0], ground), "right \(right[0]), not \(ground)", sourceLocation: sourceLocation)
        #expect(ink(left, on: ground) > 50, sourceLocation: sourceLocation)
        #expect(ink(right, on: ground) > 50, sourceLocation: sourceLocation)
    }

    @Test(arguments: Look.allCases, ["日", "語", "한", "🚀"])
    func aWideCharacterIsDrawnWholeOnOneGround(_ look: Look, _ character: String) async throws {
        let (text, ground) = switch look {
        case .plain: (character, Self.screen)
        case .selected: (character, Self.tinted([0x86, 0xC1, 0xBC], 0.32))
        case .colored: ("\u{1b}[41m\(character)\u{1b}[0m", Self.red)
        case .reversed: ("\u{1b}[7m\(character)\u{1b}[0m", Self.text)
        case .linked: ("\u{1b}]8;;https://a.example/\u{1b}\\\(character)\u{1b}]8;;\u{1b}\\", Self.tinted([0x9A, 0xC4, 0xD8], 0.16))
        }
        let away = "\u{1b}[2;1H"
        let left = try await pixels(text + away, columns: 0..<1, isSelected: look == .selected)
        let right = try await pixels(text + away, columns: 1..<2, isSelected: look == .selected)
        expectWhole(left, right, on: ground)
    }

    /// Its line runs under both halves, and is the same in each.
    @Test func anUnderlineRunsUnderBothHalves() async throws {
        let plain = "\u{1b}[41m日\u{1b}[0m\u{1b}[2;1H", lined = "\u{1b}[41;4m日\u{1b}[0m\u{1b}[2;1H"
        for half in [0..<1, 1..<2] {
            let without = try await pixels(plain, columns: half), with = try await pixels(lined, columns: half)
            #expect(zip(without, with).count { $0 != $1 } > 20)
        }
    }

    @Test(arguments: ["\u{1b}[1;1H", "\u{1b}[1;2H"])
    func theCursorCoversBothHalvesAndShowsTheCharacter(_ place: String) async throws {
        let text = "\u{1b}[41m日\u{1b}[0m" + place
        expectWhole(try await pixels(text, columns: 0..<1), try await pixels(text, columns: 1..<2), on: Self.text)
    }

    /// At the row's last two columns, and where it did not fit in the last one.
    @Test func aWideCharacterAtARowsEndIsWhole() async throws {
        let fits = "\u{1b}[41m12345678日\u{1b}[0m\u{1b}[3;1H"
        expectWhole(try await pixels(fits, columns: 8..<9), try await pixels(fits, columns: 9..<10), on: Self.red)
        let wraps = "\u{1b}[41m123456789日\u{1b}[0m\u{1b}[3;1H"
        expectWhole(try await pixels(wraps, row: 1, columns: 0..<1), try await pixels(wraps, row: 1, columns: 1..<2), on: Self.red)
        let over = try await pixels(wraps, columns: 9..<10)
        #expect(isAbout(over[0], Self.red), "\(over[0])")
        #expect(ink(over, on: over[0]) == 0)
    }

    /// The blank left at a row's end after a wide character is no second half of one.
    @Test func aBlankAfterAWideCharacterKeepsItsOwnGround() async throws {
        let blank = try await pixels("日\u{1b}[41m \u{1b}[0m\u{1b}[3;1H", columns: 2..<3)
        #expect(isAbout(blank[0], Self.red) && ink(blank, on: Self.red) == 0)
    }

    @Test func aWideCharacterMovedByAResizeIsWhole() async throws {
        let text = "\u{1b}[41m12345678日\u{1b}[0m"
        for (columns, row, at) in [(9, 1, 0), (8, 1, 0), (12, 0, 8)] {
            let left = try await pixels(text + "\r\n", row: row, columns: at..<(at + 1), resizedTo: columns)
            let right = try await pixels(text + "\r\n", row: row, columns: (at + 1)..<(at + 2), resizedTo: columns)
            expectWhole(left, right, on: Self.red)
        }
    }
}

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct TerminalViewTests {
    // MARK: - The keyboard

    @Test func noKeyboardLearnsCorrectsPredictsOrRewrites() async throws {
        let view = Harness(real: true).view()
        let traits: any UITextInputTraits = view
        #expect(traits.autocorrectionType == .no && traits.spellCheckingType == .no && traits.autocapitalizationType == UITextAutocapitalizationType.none)
        #expect(traits.smartQuotesType == .no && traits.smartDashesType == .no && traits.smartInsertDeleteType == .no)
        #expect(traits.inlinePredictionType == .no && traits.writingToolsBehavior == UIWritingToolsBehavior.none)
        #expect(traits.keyboardAppearance == .dark)
    }

    @Test func theKeyboardIsGivenNothingOfWhatWasTyped() async throws {
        let harness = Harness(real: true)
        try await harness.open()
        let view = harness.view()
        for letter in "hunter2" { view.insertText(String(letter)) }
        let all = try #require(view.textRange(from: view.beginningOfDocument, to: view.endOfDocument))
        #expect(view.text(in: all) == "" && view.hasText)
        try await eventually { harness.shell.typed == Data("hunter2".utf8) }
    }

    @Test func composingSendsNothingUntilItSettles() async throws {
        let harness = Harness(real: true)
        try await harness.open()
        let view = harness.view()
        view.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0))
        view.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0))
        let marked = try #require(view.markedTextRange)
        #expect(view.text(in: marked) == "にほん" && !view.composing.isHidden)
        view.insertText("日本")
        #expect(view.markedTextRange == nil && view.composing.isHidden)
        try await eventually { harness.shell.typed == Data("日本".utf8) }
        view.setMarkedText("é", selectedRange: NSRange(location: 1, length: 0))
        view.unmarkText()
        try await eventually { harness.shell.typed == Data("日本é".utf8) }
    }

    @Test func backspaceIsTheShellsUnlessSomethingIsComposed() async throws {
        let harness = Harness(real: true)
        try await harness.open()
        let view = harness.view()
        view.setMarkedText("x", selectedRange: NSRange(location: 1, length: 0))
        view.deleteBackward()
        #expect(view.markedTextRange == nil)
        view.deleteBackward()
        try await eventually { harness.shell.typed == Data([0x7f]) }
    }

    @Test func leavingTheViewSendsNothingOfWhatWasComposed() async throws {
        let harness = Harness(real: true)
        try await harness.open()
        let view = harness.view()
        view.setMarkedText("secret", selectedRange: NSRange(location: 6, length: 0))
        _ = view.resignFirstResponder()
        #expect(view.markedTextRange == nil)
        try await Task.sleep(for: .milliseconds(50))
        #expect(harness.shell.typed.isEmpty)
    }

    @Test func leavingTheAppTakesWhatIsComposedOffTheKeyboard() async throws {
        let rig = try TerminalVouchingTests.Rig()
        let harness = Harness(real: true)
        try await harness.open()
        let view = harness.view()
        rig.window.rootViewController = UIViewController()
        rig.window.rootViewController?.view.addSubview(view)
        rig.window.isHidden = false
        defer { rig.window.isHidden = true }
        view.setMarkedText("secret", selectedRange: NSRange(location: 6, length: 0))
        NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: rig.window.windowScene)
        #expect(view.markedTextRange == nil && view.composing.isHidden)
        try await Task.sleep(for: .milliseconds(50))
        #expect(harness.shell.typed.isEmpty)
    }

    /// Until someone is let back in, nothing of what it showed is on screen.
    @Test(arguments: [TerminalSession.Event.reattaching, .askingFaceID, .paused(.faceIDNeeded)])
    func whatItShowedIsHiddenUnlessAttached(_ event: TerminalSession.Event) async throws {
        let rig = try TerminalVouchingTests.Rig()
        var frames: [[UInt8]] = []
        for text in ["\u{1b}[41m\(String(repeating: "secret ", count: 60))", ""] {
            let harness = Harness(real: true)
            try await harness.open()
            rig.show(TerminalScreen(model: harness.model))
            harness.shell.print(text + "x")
            try await eventually { harness.shell.drawn.count == 1 }
            await rig.settle()
            frames.append(rig.pixels())
            try await harness.detach(event)
            await rig.settle()
            frames.append(rig.pixels())
        }
        #expect(TerminalVouchingTests.Rig.difference(frames[0], frames[2]) > 0.05)
        #expect(TerminalVouchingTests.Rig.difference(frames[1], frames[3]) < 0.001)
        rig.window.isHidden = true
    }

    /// How someone comes back, and what the link did meanwhile.
    enum Back: CaseIterable { case closed, background, coverLifts }
    enum Link: CaseIterable { case stands, dropped }

    /// The token expired and Face ID's sheet is held open: no frame shows anything of what there
    /// was, with nothing unread or with the 250 KiB a session may be given.
    @Test(arguments: Back.allCases, [false, true])
    func whatItShowedIsHiddenUntilFaceIDSaysWhoCameBack(_ back: Back, unread: Bool) async throws {
        for link in Link.allCases { try await comesBack(back, link, unread: unread) }
    }

    private func comesBack(_ back: Back, _ link: Link, unread: Bool) async throws {
        let rig = try TerminalVouchingTests.Rig()
        defer { rig.window.isHidden = true }
        let harness = Harness(real: true)
        try await harness.open()
        rig.show(TerminalScreen(model: harness.model))
        harness.shell.print("\u{1b}[41m\(String(repeating: "secret ", count: 60))")
        try await eventually { harness.shell.drawn.count == 1 }
        await rig.settle()
        let secret = rig.pixels()

        let scene = rig.window.windowScene
        let signatures = harness.keyring.next.signatures
        harness.keyring.next.wait(true)
        harness.shell.setAnew(.faceID)
        if back == .closed {
            rig.window.rootViewController = UIViewController()
            await rig.settle()
        } else {
            NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: scene)
            harness.model.setActive(false)
            NotificationCenter.default.post(name: UIScene.didEnterBackgroundNotification, object: scene)
            // What was committed is on screen some frames later, and the app is away longer.
            try await Task.sleep(for: .milliseconds(50))
        }
        if unread { for _ in 0..<62 { harness.shell.print(String(repeating: "secret ", count: 590)) } }
        if link == .dropped { harness.shell.yield(.reattaching) }
        // One from an attach made while no one was here.
        harness.shell.yield(.attached)
        switch back {
        case .closed: rig.show(TerminalScreen(model: harness.model))
        case .background:
            harness.model.setActive(true)
            NotificationCenter.default.post(name: UIScene.didActivateNotification, object: scene)
        case .coverLifts:
            // The cover goes before SwiftUI says the scene is active.
            NotificationCenter.default.post(name: UIScene.didActivateNotification, object: scene)
        }
        for (index, frame) in await rig.frames().enumerated() {
            #expect(
                TerminalVouchingTests.Rig.difference(secret, frame) > 0.05, "\(back), \(link), unread \(unread), frame \(index)")
            if back == .coverLifts, index == 10 { harness.model.setActive(true) }
        }
        #expect(harness.model.state != .attached)
        try await eventually { harness.keyring.next.signatures == signatures + 1 }
        #expect(harness.model.state != .attached)
        harness.model.hide()
    }

    /// Once Face ID matched it is there again.
    @Test(arguments: [false, true])
    func whatItShowedComesBackWithFaceID(closed: Bool) async throws {
        let rig = try TerminalVouchingTests.Rig()
        defer { rig.window.isHidden = true }
        let harness = Harness(real: true)
        try await harness.open()
        rig.show(TerminalScreen(model: harness.model))
        harness.shell.print("\u{1b}[41m\(String(repeating: "secret ", count: 60))")
        try await eventually { harness.shell.drawn.count == 1 }
        await rig.settle()
        let secret = rig.pixels()
        harness.shell.setAnew(.faceID)
        if closed {
            rig.window.rootViewController = UIViewController()
            await rig.settle()
            rig.show(TerminalScreen(model: harness.model))
        } else {
            harness.model.setActive(false)
            harness.model.appWentToBackground()
            harness.model.setActive(true)
        }
        try await eventually { harness.model.state == .attached }
        harness.model.dismissBanner()
        await rig.settle()
        #expect(TerminalVouchingTests.Rig.difference(secret, rig.pixels()) < 0.2)
    }

    private final class Spoken: UIDictationPhrase {
        override var text: String { "said" }
    }

    @Test func dictationIsNotTaken() async throws {
        let harness = Harness(real: true)
        try await harness.open()
        harness.view().insertDictationResult([Spoken()])
        try await Task.sleep(for: .milliseconds(50))
        #expect(harness.shell.typed.isEmpty)
    }

    /// Odd positions from a keyboard must not crash the app.
    @Test func oddRangesAreTaken() {
        let view = Harness(real: true).view()
        for range in [NSRange(location: 99, length: 4), NSRange(location: 0, length: .max), NSRange(location: 1, length: 0)] {
            view.setMarkedText("ab", selectedRange: range)
            #expect(view.selectedTextRange != nil)
            #expect(view.text(in: TerminalTextRange(range)) != nil)
        }
        #expect(view.position(from: view.endOfDocument, offset: .max) == nil)
        #expect(view.position(from: view.beginningOfDocument, offset: -1) == nil)
    }

    @Test func onlyAnAttachedTerminalTakesTheKeyboard() async throws {
        let harness = Harness(real: true)
        let view = harness.view()
        #expect(!view.canBecomeFirstResponder)
        try await harness.open()
        #expect(view.canBecomeFirstResponder)
        try await harness.detach()
        #expect(!view.canBecomeFirstResponder)
    }

    // MARK: - The pasteboard

    @Test func nothingIsCopiedUnasked() async throws {
        let harness = Harness(real: true)
        try await harness.open()
        UIPasteboard.general.items = []
        let before = UIPasteboard.general.changeCount
        let view = harness.view()
        harness.shell.print("hello world\u{1b}]52;c;aGVsbG8=\u{7}")
        try await eventually { harness.real.frame?.screen.rows[0].text.contains("world") == true }
        view.insertText("typed")
        harness.model.ask(.selectWord(x: 4, y: 4))
        harness.model.ask(.endSelection)
        try await eventually { harness.real.hasSelection }
        #expect(view.canPerformAction(#selector(UIResponder.copy(_:)), withSender: nil))
        #expect(UIPasteboard.general.changeCount == before)
        view.copy(nil)
        try await eventually { UIPasteboard.general.changeCount > before }
        #expect(UIPasteboard.general.string == "hello")
        UIPasteboard.general.items = []
    }

    // MARK: - Drawing and size

    @Test(arguments: [CGSize(width: 390, height: 400), CGSize(width: 1, height: 1), CGSize(width: 9000, height: 20000)])
    func theGridFitsTheViewWithinTheBounds(_ size: CGSize) {
        let painter = TerminalPainter(fontSize: 13, scale: 3)
        let grid = painter.size(fitting: size)
        #expect(Limits.columns.contains(grid.columns) && Limits.rows.contains(grid.rows))
        #expect((1...1000).contains(grid.columns) && (1...1000).contains(grid.rows))
        if size.width == 390 {
            #expect(grid.columns == Int(390 / painter.cell.width) && grid.rows == Int(400 / painter.cell.height))
        }
    }

    @Test func theViewsSizeReachesTheEngineAndTheShell() async throws {
        let harness = Harness(real: true)
        try await harness.open()
        let view = harness.view()
        let grid = view.painter.size(fitting: view.bounds.size)
        try await eventually { harness.real.columns == grid.columns && harness.real.rows == grid.rows }
        try await eventually { harness.shell.sizes.last == TerminalSize(cols: grid.columns, rows: grid.rows) }
    }

    @Test func theTextIsFrom10To18Points() {
        let view = Harness(real: true).view()
        #expect(view.fontSize == 13)
        view.setFontSize(3)
        #expect(view.fontSize == 10)
        view.setFontSize(99)
        #expect(view.fontSize == 18)
    }

    /// What is drawn by damage is what a whole drawing would give, colors of the screen included.
    @Test func drawingByDamageShowsWhatDrawingAllWould() async throws {
        let rig = try TerminalVouchingTests.Rig()
        let harness = Harness(real: true)
        try await harness.open()
        let view = harness.view()
        rig.window.rootViewController = UIViewController()
        rig.window.rootViewController?.view.addSubview(view)
        rig.window.isHidden = false
        defer { rig.window.isHidden = true }
        let steps = [
            "hello\r\nworld", "\u{1b}[8;9H", "\u{1b}[3;2H", "\u{1b}[?25l", "\u{1b}[?25h", "\u{1b}[1;1HJ","\u{1b}[5;5H\u{1b}[41mred\u{1b}[0m", "\u{1b}]11;#402020\u{7}", "\u{1b}]10;#00ff00\u{7}",
            "\u{1b}[?5h", "\u{1b}[?5l", "日本 é https://example.com/a", "\u{1b}[2J\u{1b}[Hdone"
        ]
        var offset = 0
        for step in steps {
            harness.shell.print(step)
            offset += step.utf8.count
            try await eventually { harness.shell.drawn.last == UInt64(offset) }
            await rig.settle()
            try await Task.sleep(for: .milliseconds(60))
            let incremental = rig.pixels()
            view.setNeedsDisplay()
            await rig.settle()
            #expect(incremental == rig.pixels(), "after \(step.debugDescription)")
        }
    }

    /// On the real view, drawn by damage: its row marked by it, by a cell beside it, by the cursor
    /// alone, and by each of its own two cells being written over.
    @Test func damageKeepsAWideCharacterWhole() async throws {
        let rig = try TerminalVouchingTests.Rig()
        let harness = Harness(real: true)
        try await harness.open()
        let view = harness.view()
        rig.window.rootViewController = UIViewController()
        rig.window.rootViewController?.view.addSubview(view)
        rig.window.isHidden = false
        let cell = view.painter.cell
        /// The share of a cell of the first row that is ink, and its ground, from the middle of its top.
        func look(_ column: Int) -> (ink: Int, ground: [UInt8]) {
            let all = rig.pixels()
            func at(_ x: Int, _ y: Int) -> [UInt8] { Array(all[(y * 390 + x) * 4..<(y * 390 + x) * 4 + 3]) }
            let left = Int((CGFloat(column) * cell.width).rounded(.up)), right = Int(CGFloat(column + 1) * cell.width)
            let ground = at((left + right) / 2, 1)
            var ink = 0
            for y in 1..<Int(cell.height) - 1 {
                for x in left..<right where zip(at(x, y), ground).contains(where: { abs(Int($0) - Int($1)) > 25 }) { ink += 1 }
            }
            return (ink, ground)
        }
        func isRed(_ color: [UInt8]) -> Bool { zip(color, TerminalPainterTests.red).allSatisfy { abs(Int($0) - Int($1)) <= 12 } }
        var offset = 0
        func show(_ text: String) async throws {
            harness.shell.print(text)
            offset += text.utf8.count
            try await eventually { harness.shell.drawn.last == UInt64(offset) }
            await rig.settle()
        }
        for step in ["\u{1b}[41m日\u{1b}[0m\u{1b}[3;1H", "\u{1b}[1;6Hx\u{1b}[3;1H", "\u{1b}[1;4H", "\u{1b}[3;1H"] {
            try await show(step)
            for column in [0, 1] {
                let (ink, ground) = look(column)
                #expect(isRed(ground) && ink > 8, "column \(column) after \(step.debugDescription): \(ink) on \(ground)")
            }
        }
        try await show("\u{1b}[1;2H\u{1b}[41mz\u{1b}[0m\u{1b}[3;1H")
        #expect(look(0).ink == 0 && look(1).ink > 8 && isRed(look(1).ground))
        try await show("\u{1b}[1;1H\u{1b}[41m日\u{1b}[0m\u{1b}[1;1H\u{1b}[41mz\u{1b}[0m\u{1b}[3;1H")
        #expect(look(0).ink > 8 && look(1).ink == 0 && isRed(look(0).ground))
    }

    @Test func theTerminalIsDarkInEitherAppearance() async throws {
        let harness = Harness(real: true)
        let view = harness.view()
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            #expect(view.backgroundColor?.resolvedColor(with: traits) == UIColor(RGB(0x1A, 0x26, 0x2D)))
        }
        #expect(view.overrideUserInterfaceStyle == .dark)
    }

    // MARK: - VoiceOver

    @Test func voiceOverReadsTheRowsAndLeadsToTheirLinks() async throws {
        let harness = Harness(real: true)
        try await harness.open()
        let view = harness.view()
        harness.shell.print("one  two\r\n\r\nsee https://example.com/x\r\n\u{1b}[8msecret\u{1b}[0m")
        try await eventually { harness.real.frame?.links.count == 1 }
        let rows = try #require(view.accessibilityElements as? [UIAccessibilityElement])
        #expect(rows.map(\.accessibilityLabel) == ["one  two", "see https://example.com/x"])
        #expect(view.accessibilityLabel == "Terminal")
        let action = try #require(rows[1].accessibilityCustomActions?.first)
        #expect(action.actionHandler?(action) == true)
        #expect(harness.model.link?.destination == "https://example.com/x")
    }

    @Test func voiceOverLeadsToLinksThatWereSetToo() async throws {
        let harness = Harness(real: true)
        try await harness.open()
        let view = harness.view()
        harness.shell.print("a \u{1b}]8;;https://one.example/\u{1b}\\one\u{1b}]8;;\u{1b}\\ b \u{1b}]8;;https://two.example/\u{1b}\\two\u{1b}]8;;\u{1b}\\")
        try await eventually { harness.real.frame?.screen.rows[0].text.contains("two") == true }
        let rows = try #require(view.accessibilityElements as? [UIAccessibilityElement])
        let actions = try #require(rows.first?.accessibilityCustomActions)
        #expect(actions.count == 2)
        for (action, destination) in zip(actions, ["https://one.example/", "https://two.example/"]) {
            #expect(action.actionHandler?(action) == true)
            try await eventually { harness.model.link?.destination == destination }
        }
    }
}
