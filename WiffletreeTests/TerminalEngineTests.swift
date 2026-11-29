import Foundation
import GhosttyTerminal
import Testing
@testable import Wiffletree
@testable import WiffletreeKit

@MainActor
private func eventually(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    #expect(condition(), sourceLocation: sourceLocation)
}

private func output(_ text: String, at offset: UInt64 = 0) -> TerminalOutput {
    TerminalOutput(offset: offset, bytes: TerminalBytes(Data(text.utf8)))
}

/// The thread that owns an engine, and the surface that only takes what it publishes.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct TerminalWorkerTests {
    private let gate = AsyncStream<Void>.makeStream()

    private func surface(_ engine: FakeEngine) -> EngineSurface { EngineSurface(make: { _ in engine }) }

    /// So long that a busy Mac does not look like a blocked main thread.
    private func tickUntilStalled(_ surface: EngineSurface) -> Int {
        for tick in 1...20 {
            surface.tick()
            if surface.isStalled { return tick }
        }
        return 0
    }

    @Test func outputIsAppliedOffTheMainThreadAndPublished() async throws {
        let engine = try await FakeEngine.make()
        engine.set { ($0.pieces, $0.replies) = (2, Data("r".utf8)) }
        let surface = surface(engine)
        let answers = await surface.feed(output("abcde"))
        #expect(engine.fed == Data("abcde".utf8) && answers == Data("rrr".utf8))
        try await eventually { surface.frame != nil }
        #expect(surface.columns == 20 && surface.rows == 5)
        #expect(!engine.wasOnMain)
    }

    @Test func anEngineThatBlocksHoldsUpNothing() async throws {
        let engine = try await FakeEngine.make()
        let surface = surface(engine)
        try await eventually { surface.frame != nil }
        engine.set { $0.feedGate = gate.stream }
        let feeding = Task { await surface.feed(output("x")) }
        try await eventually { engine.calls.contains("feed") }
        let start = ContinuousClock.now
        #expect(surface.ask(.text("a"), era: 0))
        surface.resize(to: Terminal.Size(columns: 9, rows: 9, cellWidth: 1, cellHeight: 1))
        surface.tick()
        #expect(ContinuousClock.now - start < .seconds(1))
        #expect(!engine.calls.contains("key a"))
        gate.continuation.finish()
        _ = await feeding.value
        try await eventually { engine.calls.contains("key a") && engine.calls.contains("resize 9x9") }
    }

    @Test func twoSecondsWithoutAnAnswerIsAStallAndAnAnswerEndsIt() async throws {
        let engine = try await FakeEngine.make()
        let surface = surface(engine)
        try await eventually { surface.frame != nil }
        for _ in 0..<20 { surface.tick() }
        #expect(!surface.isStalled)
        engine.set { $0.feedGate = gate.stream }
        let feeding = Task { await surface.feed(output("x")) }
        try await eventually { engine.calls.contains("feed") }
        // The first sees what finished before.
        let ticks = tickUntilStalled(surface)
        #expect(EngineSurface.tick * (ticks - 1) <= .seconds(2) && EngineSurface.tick * ticks >= .seconds(2))
        gate.continuation.finish()
        _ = await feeding.value
        surface.tick()
        #expect(!surface.isStalled)
    }

    /// Slow is not stuck: each call that comes back starts the count again.
    @Test func manySlowCallsAreNoStall() async throws {
        let engine = try await FakeEngine.make()
        let surface = surface(engine)
        for index in 0..<3 {
            let held = AsyncStream<Void>.makeStream()
            engine.set { $0.feedGate = held.stream }
            let feeds = engine.calls.count { $0 == "feed" }
            let feeding = Task { await surface.feed(output("x", at: UInt64(index))) }
            try await eventually { engine.calls.count { $0 == "feed" } == feeds + 1 }
            for _ in 0..<7 {
                surface.tick()
                #expect(!surface.isStalled)
            }
            held.continuation.finish()
            _ = await feeding.value
        }
    }

    @Test func anAbandonedEngineGivesUpItsFeedAndPublishesNothingMore() async throws {
        let engine = try await FakeEngine.make()
        engine.set { $0.outcome = .input(Data("late".utf8)) }
        let surface = surface(engine)
        try await eventually { surface.frame != nil }
        var heard = 0
        surface.onOutcome = { _, _ in heard += 1 }
        engine.set { $0.feedGate = gate.stream }
        let feeding = Task { await surface.feed(output("x")) }
        try await eventually { engine.calls.contains("feed") }
        _ = surface.ask(.text("a"), era: 0)
        surface.abandon()
        #expect(await feeding.value.isEmpty)
        #expect(await surface.feed(output("y")).isEmpty)
        #expect(!surface.ask(.text("b"), era: 0))
        gate.continuation.finish()
        try await Task.sleep(for: .milliseconds(100))
        #expect(heard == 0 && !engine.calls.contains("key a"))
    }

    @Test func anEngineThatFailsOffersRestart() async throws {
        let engine = try await FakeEngine.make()
        engine.set { $0.fails = true }
        let surface = surface(engine)
        #expect(await surface.feed(output("x")).isEmpty)
        try await eventually { surface.isStalled }
        surface.tick()
        #expect(surface.isStalled)
    }

    @Test func typingGoesBeforeTheRestOfAFlood() async throws {
        let engine = try await FakeEngine.make()
        engine.set { ($0.pieces, $0.feedGate) = (1, gate.stream) }
        let surface = surface(engine)
        let feeding = Task { await surface.feed(output("flood")) }
        try await eventually { engine.calls.contains("feed") }
        _ = surface.ask(.text("^C"), era: 0)
        engine.set { $0.feedGate = nil }
        gate.continuation.finish()
        _ = await feeding.value
        let typed = try #require(engine.calls.firstIndex(of: "key ^C"))
        #expect(engine.calls[..<typed].count { $0 == "feed" } < 5)
    }

    @Test func requestsAreLimitedAndWhatComesTooOftenIsJoined() async throws {
        let engine = try await FakeEngine.make()
        engine.set { $0.applyGate = gate.stream }
        let surface = surface(engine)
        _ = surface.ask(.text("first"), era: 0)
        try await eventually { engine.calls.contains("key first") }
        for _ in 0..<3 { _ = surface.ask(.scroll(2, x: 0, y: 0), era: 0) }
        for _ in 0..<3 { _ = surface.ask(.extendSelection(x: 1, y: 1), era: 0) }
        for _ in 0..<(TerminalWorker.requestLimit - 2) { #expect(surface.ask(.text("k"), era: 0)) }
        #expect(!surface.ask(.text("too many"), era: 0))
        engine.set { $0.applyGate = nil }
        gate.continuation.finish()
        try await eventually { engine.calls.count { $0 == "key k" } == TerminalWorker.requestLimit - 2 }
        #expect(engine.calls.contains("scroll 6") && engine.calls.count { $0 == "extend" } == 1)
        #expect(!engine.calls.contains("key too many"))
    }

    @Test func forgottenRequestsAreNotMade() async throws {
        let engine = try await FakeEngine.make()
        engine.set { $0.applyGate = gate.stream }
        let surface = surface(engine)
        _ = surface.ask(.text("first"), era: 0)
        try await eventually { engine.calls.contains("key first") }
        _ = surface.ask(.text("secret"), era: 0)
        surface.forgetRequests()
        gate.continuation.finish()
        _ = await surface.feed(output("x"))
        #expect(!engine.calls.contains("key secret"))
    }

    @Test func outcomesComeInOrderWithTheirEra() async throws {
        let engine = try await FakeEngine.make()
        engine.set { $0.outcome = .input(Data("x".utf8)) }
        let surface = surface(engine)
        var eras: [Int] = []
        surface.onOutcome = { _, era in eras.append(era) }
        for era in 0..<20 { _ = surface.ask(.text("k"), era: era) }
        try await eventually { eras.count == 20 }
        #expect(eras == Array(0..<20))
    }

    @Test func droppedSurfacesLetTheirEnginesGo() async throws {
        let engine = try await FakeEngine.make()
        weak var dropped: EngineSurface?
        do {
            let surface = surface(engine)
            _ = await surface.feed(output("x"))
            dropped = surface
        }
        try await eventually { dropped == nil }
    }

    @Test func nothingTypedOrShownIsPrinted() async throws {
        let secret = "hunter2"
        let surface = EngineSurface()
        _ = await surface.feed(output(secret))
        try await eventually { surface.frame?.screen.rows.first?.text.contains(secret) == true }
        let values: [Any] = [
            surface, surface.frame as Any, TerminalRequest.text(secret), TerminalRequest.paste(secret, confirmed: true),
            TerminalOutcome.input(Data(secret.utf8)), TerminalOutcome.copied(secret),
            TerminalWorker.Event.outcome(.confirmPaste(secret), era: 1)
        ]
        for value in values {
            var dumped = ""
            dump(value, to: &dumped)
            for printed in ["\(value)", String(reflecting: value), dumped] { #expect(!printed.contains(secret)) }
        }
    }
}

/// Ghostty's engine, as the screen uses it.
@Suite(.timeLimit(.minutes(1)))
struct GhosttyEngineTests {
    private func engine(_ text: String = "", columns: Int = 40, rows: Int = 5) async throws -> GhosttyEngine {
        let engine = try await GhosttyEngine(size: Terminal.Size(columns: columns, rows: rows, cellWidth: 8, cellHeight: 16))
        var rest = Data(text.utf8)
        while !rest.isEmpty { rest = Data(rest.dropFirst(try await engine.feed(rest).consumed)) }
        _ = try await engine.frame()
        return engine
    }

    @Test func itIsTidalDark() async throws {
        let screen = try await engine().frame().screen
        #expect(screen.background == RGB(0x1A, 0x26, 0x2D) && screen.foreground == RGB(0xF3, 0xF2, 0xED))
    }

    @Test(arguments: [
        ("\u{1b}[6n", "\u{1b}[1;1R"), ("\u{1b}[c", "\u{1b}[?"), ("\u{1b}[21t", ""), ("\u{1b}]52;c;?\u{7}", "")
    ])
    func whatAProgramAsksIsAnsweredOrNot(_ query: String, _ start: String) async throws {
        let engine = try await engine()
        let replies = String(decoding: try await engine.feed(Data(query.utf8)).replies, as: UTF8.self)
        #expect(start.isEmpty ? replies.isEmpty : replies.hasPrefix(start))
    }

    @Test func typingIsBytes() async throws {
        let engine = try await engine()
        #expect(try await engine.apply(.text("é")) == .input(Data("é".utf8)))
        #expect(try await engine.apply(.key(KeyInput(.enter))) == .input(Data("\r".utf8)))
        #expect(try await engine.apply(.key(TerminalTyping.control("c"))) == .input(Data([3])))
        #expect(try await engine.apply(.key(TerminalTyping.control("C"))) == .input(Data([3])))
        #expect(try await engine.apply(.key(TerminalTyping.control("["))) == .input(Data([27])))
        #expect(try await engine.apply(.key(KeyInput(.up))) == .input(Data("\u{1b}[A".utf8)))
    }

    @Test(arguments: ["a\nb", "a\rb", "a\r\nb", "a\n"])
    func aPasteOfMoreThanOneLineAsksWhateverWasPrinted(_ text: String) async throws {
        for printed in ["", "\u{1b}[?2004h"] {
            #expect(try await engine(printed).apply(.paste(text, confirmed: false)) == .confirmPaste(text))
        }
    }

    @Test func aPasteIsTypedOnceConfirmed() async throws {
        let plain = try await engine()
        #expect(try await plain.apply(.paste("ls", confirmed: false)) == .input(Data("ls".utf8)))
        guard case .input(let typed) = try await plain.apply(.paste("a\nb", confirmed: true)) else {
            Issue.record("It was not typed")
            return
        }
        #expect(String(decoding: typed, as: UTF8.self).hasPrefix("a"))
        let bracketing = try await engine("\u{1b}[?2004h")
        #expect(try await bracketing.apply(.paste("a\nb", confirmed: true)) == .input(Data("\u{1b}[200~a\nb\u{1b}[201~".utf8)))
    }

    @Test func aTapFindsTheLinkThatWasPrintedOrSet() async throws {
        let printed = try await engine("see https://example.com/a. now")
        #expect(try await printed.apply(.tap(column: 10, row: 0, x: 84, y: 8)) == .link("https://example.com/a"))
        #expect(try await printed.apply(.tap(column: 1, row: 0, x: 12, y: 8)) == .nothing)
        let set = try await engine("\u{1b}]8;;https://example.com/b\u{1b}\\click\u{1b}]8;;\u{1b}\\")
        #expect(try await set.apply(.tap(column: 2, row: 0, x: 20, y: 8)) == .link("https://example.com/b"))
        let other = try await engine("\u{1b}]8;;file:///etc/passwd\u{1b}\\click\u{1b}]8;;\u{1b}\\ javascript:alert(1)")
        #expect(try await other.apply(.tap(column: 2, row: 0, x: 20, y: 8)) == .nothing)
        #expect(try await other.apply(.tap(column: 9, row: 0, x: 76, y: 8)) == .nothing)
    }

    @Test func linksAreMarkedCellByCellAcrossRows() async throws {
        let engine = try await engine("go https://example.com/a/long/path\r\nhttp:/no https://b.example x", columns: 20)
        _ = try await engine.feed(Data("\u{1b}[H".utf8))
        let links = try await engine.frame().links
        #expect(links.map(\.destination) == ["https://example.com/a/long/path", "https://b.example"])
        #expect(links.first?.cells == [0: 3..<20, 1: 0..<14])
    }

    /// A screen made of links costs a bounded number of looks.
    @Test func aScreenFullOfLinksIsDrawnInTime() async throws {
        let engine = try await engine(String(repeating: "http://a.b/", count: 400), columns: 200, rows: 50)
        let start = ContinuousClock.now
        _ = try await engine.feed(Data("x".utf8))
        _ = try await engine.frame()
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func aTapIsAClickForAProgramThatTakesTheMouse() async throws {
        let engine = try await engine("\u{1b}[?1000h\u{1b}[?1006h")
        #expect(try await engine.apply(.tap(column: 2, row: 1, x: 20, y: 24)) == .input(Data("\u{1b}[<0;3;2M\u{1b}[<0;3;2m".utf8)))
        #expect(try await engine.apply(.scroll(-2, x: 20, y: 24)) == .input(Data(String(repeating: "\u{1b}[<64;3;2M", count: 2).utf8)))
    }

    @Test func scrollingSendsArrowsToAPager() async throws {
        let engine = try await engine("\u{1b}[?1049h\u{1b}[?1007h")
        #expect(try await engine.apply(.scroll(2, x: 0, y: 0)) == .input(Data("\u{1b}[B\u{1b}[B".utf8)))
    }

    @Test func aWordIsSelectedExtendedAndCopied() async throws {
        let engine = try await engine("hello world")
        _ = try await engine.apply(.selectWord(x: 60, y: 8))
        #expect(try await engine.apply(.copy) == .copied("world"))
        _ = try await engine.apply(.tap(column: 20, row: 2, x: 164, y: 40))
        #expect(try await engine.apply(.copy) == .nothing)
        _ = try await engine.apply(.selectWord(x: 12, y: 8))
        _ = try await engine.apply(.extendSelection(x: 84, y: 8))
        _ = try await engine.apply(.endSelection)
        #expect(try await engine.apply(.copy) == .copied("hello world"))
        #expect(try await engine.frame().screen.rows[0].selected != nil)
    }

    @Test func typingShowsTheBottomAgain() async throws {
        let engine = try await engine((1...50).map { "line \($0)" }.joined(separator: "\r\n"))
        _ = try await engine.apply(.scroll(-20, x: 0, y: 0))
        #expect(try await engine.frame().screen.rows.last?.readText != "line 50")
        _ = try await engine.apply(.text("x"))
        #expect(try await engine.frame().screen.rows.last?.readText == "line 50")
    }
}

struct TerminalLinkTests {
    @Test(arguments: [
        "https://example.com", "http://example.com:8080/a?b=c#d", "HTTPS://EXAMPLE.COM/",
        "https://example.com/?to=https://other.example/@x", "http://192.168.1.1/"
    ])
    func aWebLinkIsShownWhole(_ text: String) throws {
        let link = try #require(TerminalLink(text))
        #expect(link.destination == text)
        #expect(link.inSafari?.absoluteString == "x-safari-\(text)")
        #expect(link.inSafari?.scheme?.lowercased().hasPrefix("x-safari-http") == true)
    }

    @Test(arguments: [
        "", "example.com", "file:///etc/passwd", "javascript:alert(1)", "data:text/html,x", "tel:911", "sms:1", "wiffletree://x",
        "x-safari-https://example.com", "https://", "https:///path", "https://user@example.com", "https://user:pw@example.com",
        "https://bank.example@evil.example/", "ftp://example.com", "https:example.com", "itms-apps://x", "shortcuts://run"
    ])
    func anythingElseIsNoLink(_ text: String) {
        #expect(TerminalLink(text) == nil)
    }

    /// 63 characters is the most of a label, and 253 of a name.
    @Test(arguments: [63, 64], [253, 254])
    func aHostThatCannotBeLookedUpIsNoLink(label: Int, length: Int) {
        let first = String(repeating: "a", count: label)
        var host = first
        while host.count + 2 <= length { host += ".b" }
        if host.count < length { host += "c" }
        #expect(host.count == length)
        #expect((TerminalLink("https://\(host)/") != nil) == (label == 63 && length == 253))
    }

    static let long = "device.sso.us-east-1.amazonaws.com.\(String(repeating: "login-verify.", count: 12))attacker.example"

    @Test(arguments: [(9, 4), (12, 4), (30, 4), (45, 4), (0, 4), (1, 1)])
    func aHostThatDoesNotFitLosesItsBeginning(columns: Int, lines: Int) throws {
        let link = try #require(TerminalLink("https://\(Self.long)/path?to=https://bank.example"))
        let shown = link.host(columns: columns, lines: lines)
        #expect(shown.count <= max(columns * lines, 2))
        #expect(shown.hasPrefix("…") && Self.long.hasSuffix(shown.dropFirst()))
        if columns * lines >= 17 { #expect(shown.hasSuffix("attacker.example")) }
    }

    @Test func aHostThatFitsIsWhole() throws {
        let link = try #require(TerminalLink("https://example.com/a"))
        #expect(link.host(columns: 11, lines: 1) == "example.com")
        #expect(link.host(columns: 10, lines: 1) == "…ample.com")
    }

    /// A name that only looks like another is shown as the network will look it up.
    @Test func aHostInOtherLettersIsShownAsItIsLookedUp() throws {
        let link = try #require(TerminalLink("https://аpple.com/"))
        #expect(link.destination.contains("xn--") && link.destination.unicodeScalars.allSatisfy(\.isASCII))
    }
}
