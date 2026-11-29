import Foundation
import Testing

@testable import GhosttyTerminal

extension Tests.InputTests {
    @Test(arguments: [
        (KeyInput(.character("a"), text: "a", unshifted: "a"), "a"),
        (
            KeyInput(
                .character("a"), modifiers: .shift, consumed: .shift, text: "A", unshifted: "a"), "A"
        ),
        (KeyInput(.character("a"), modifiers: .control, text: "a", unshifted: "a"), "\u{1}"),
        (KeyInput(.character("c"), modifiers: .control, text: "\u{3}", unshifted: "c"), "\u{3}"),
        (
            KeyInput(
                .character("a"), modifiers: .option, consumed: .option, text: "å", unshifted: "a"),
            "å"
        ),
        (KeyInput(text: "日本"), "日本"),
        (KeyInput(.character("a"), text: "a", unshifted: "a", composing: true), ""),
        (KeyInput(.character("a"), action: .release, text: "a", unshifted: "a"), ""),
        (KeyInput(.character("a"), action: .repeat, text: "a", unshifted: "a"), "a"),
        (KeyInput(.enter), "\r"),
        (KeyInput(.tab), "\t"),
        (KeyInput(.tab, modifiers: .shift), "\u{1b}[Z"),
        (KeyInput(.escape), "\u{1b}"),
        (KeyInput(.backspace), "\u{7f}"),
        (KeyInput(.delete), "\u{1b}[3~"),
        (KeyInput(.up), "\u{1b}[A"),
        (KeyInput(.left), "\u{1b}[D"),
        (KeyInput(.right, modifiers: .control), "\u{1b}[1;5C"),
        (KeyInput(.home), "\u{1b}[H"),
        (KeyInput(.pageUp), "\u{1b}[5~"),
        (KeyInput(.function(1)), "\u{1b}OP"),
        (KeyInput(.function(12)), "\u{1b}[24~"),
    ]) func keysEncodeAsTheShellExpects(input: KeyInput, expected: String) async throws {
        #expect(try await make().key(input).text == expected)
    }

    @Test func keysFollowTheProgramsModes() async throws {
        let terminal = try await make("\u{1b}[?1h")
        #expect(try await terminal.key(KeyInput(.up)).text == "\u{1b}OA")
        try await terminal.run("\u{1b}[>1u")
        let interrupt = KeyInput(.character("c"), modifiers: .control, unshifted: "c")
        #expect(try await terminal.key(interrupt).text == "\u{1b}[99;5u")
    }

    @Test(arguments: ["", "[", "{", "\u{1b}", "x", "å"])
    func controlBracketIsEscapeWhateverItsText(text: String) async throws {
        let terminal = try await make()
        let cases: [(Modifiers, String)] = [
            ([], "\u{1b}"), (.shift, "\u{1b}"), (.option, "\u{1b}\u{1b}"),
            ([.option, .shift], "\u{1b}\u{1b}"),
        ]
        for (others, expected) in cases {
            for unshifted in ["[", nil] as [Unicode.Scalar?] {
                var input = KeyInput(
                    .character("["), modifiers: others.union(.control), text: text,
                    unshifted: unshifted)
                #expect(try await terminal.key(input).text == expected)
                input.action = .repeat
                #expect(try await terminal.key(input).text == expected)
                input.action = .release
                #expect(try await terminal.key(input).isEmpty)
                (input.action, input.composing) = (.press, true)
                #expect(try await terminal.key(input).isEmpty)
            }
        }
        // From an on-screen keyboard, with no key.
        #expect(
            try await terminal.key(KeyInput(modifiers: .control, text: "[")).text == "\u{1b}")
        #expect(try await terminal.key(KeyInput(.character("["), text: "[")).text == "[")
    }

    @Test func controlBracketIsToldApartFromEscapeForAProgramThatAsks() async throws {
        let input = KeyInput(
            .character("["), modifiers: .control, text: "[", unshifted: "[")
        for (mode, expected) in [("\u{1b}[>1u", "\u{1b}[91;5u"), ("\u{1b}[>4;2m", "\u{1b}[27;5;91~")] {
            #expect(try await make(mode).key(input).text == expected)
        }
    }

    @Test(arguments: [
        Key.function(0), .function(21), .function(.max), .function(.min), .character("é"),
    ])
    func aKeyTheEngineDoesNotKnowOnlyTypesItsText(key: Key) async throws {
        #expect(try await make().key(KeyInput(key)).isEmpty)
        #expect(try await make().key(KeyInput(key, text: "é")).text == "é")
    }

    @Test func aLongTextKeyIsNotCut() async throws {
        let text = String(repeating: "日", count: 500)
        #expect(try await make().key(KeyInput(text: text)).text == text)
    }

    @Test func theMouseIsSentOnlyToProgramsThatAsk() async throws {
        let click = MouseInput(.press, button: .left, held: true, x: 55, y: 45)
        let terminal = try await make()
        #expect(try await !terminal.wantsMouse())
        #expect(try await terminal.mouse(click).isEmpty)
        try await terminal.run("\u{1b}[?1002h\u{1b}[?1006h")
        #expect(try await terminal.wantsMouse())
        #expect(try await terminal.mouse(click).text == "\u{1b}[<0;6;3M")
        var drag = MouseInput(.move, button: .left, held: true, x: 65, y: 45)
        #expect(try await terminal.mouse(drag).text == "\u{1b}[<32;7;3M")
        drag.x = 66
        #expect(try await terminal.mouse(drag).isEmpty, "one report for each cell")
        let wheel = MouseInput(.press, button: .wheelUp, held: true, x: 0, y: 0)
        #expect(try await terminal.mouse(wheel).text == "\u{1b}[<64;1;1M")
        let release = MouseInput(.release, button: .left, held: true, x: 55, y: 45)
        #expect(try await terminal.mouse(release).text == "\u{1b}[<0;6;3m")
    }

    @Test func focusAndScrollingFollowTheProgramsModes() async throws {
        let terminal = try await make()
        #expect(try await terminal.focus(gained: true).isEmpty)
        #expect(try await !terminal.scrollingSendsArrows())
        try await terminal.run("\u{1b}[?1004h\u{1b}[?1049h\u{1b}[?1007h")
        #expect(try await terminal.focus(gained: true).text == "\u{1b}[I")
        #expect(try await terminal.focus(gained: false).text == "\u{1b}[O")
        #expect(try await terminal.scrollingSendsArrows())
    }

    @Test(arguments: [
        "\u{1b}[201~", "\u{9b}201~", "\u{1b}\u{1b}[201~", "\u{1b}[20\u{0}1~", "\u{1b}\u{5b}201~",
    ])
    func pastedTextCannotEndBracketedPasteOrSendAKey(ending: String) async throws {
        let pasted = try await make("\u{1b}[?2004h")
            .paste("a\(ending)\nrm -rf\u{3}\u{4}\u{7f}\u{85}")
        guard case .bytes(let bytes) = pasted else {
            Issue.record("a bracketed paste needs no confirmation")
            return
        }
        let text = bytes.text
        #expect(text.hasPrefix("\u{1b}[200~") && text.hasSuffix("\u{1b}[201~"))
        let inside = text.unicodeScalars.dropFirst(6).dropLast(6)
        let controls = inside.filter { $0.properties.generalCategory == .control }
        #expect(controls.elementsEqual(["\n"]))
    }

    @Test func anUnbracketedPasteOfSeveralLinesAsksFirst() async throws {
        let terminal = try await make()
        #expect(try await terminal.paste("ls é") == .bytes(Data("ls é")))
        for text in ["ls\nrm", "ls\r", "ls\r\n"] {
            #expect(try await terminal.paste(text) == .needsConfirmation)
        }
        #expect(try await terminal.pasteAnyway("ls\nrm\u{1b}[A\u{9b}A").text == "ls\rrm [A A")
        #expect(try await terminal.paste("") == .bytes(Data()))
        let long = String(repeating: "x", count: 100_000)
        #expect(try await terminal.paste(long) == .bytes(Data(long)))
    }
}
