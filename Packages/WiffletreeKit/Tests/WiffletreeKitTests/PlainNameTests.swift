import Testing
import WiffletreeKit

/// The same cases as the Mac's.
struct PlainNameTests {
    @Test(arguments: [
        ("iPhone", "e4519b07", "iPhone (e4519b07)"), ("iPad (b07d22e4)\n\u{202e}", "e4519b07", "iPad (b07d22e4) (e4519b07)"),
        ("", "e4519b07", "A device with no name (e4519b07)"), ("iPhone", "\u{202e}x\ne4", "iPhone (e4)"),
        ("iPhone", "xyz", "iPhone"), ("iPhone", "e4519b07e4519b07", "iPhone (e4519b07)"),
        ("\u{200b}\u{2800} \u{feff}", "", "A device with no name"), ("a\tb\n\nc  ", "", "a b c"), ("אב", "", "\u{2068}אב\u{2069}")
    ])
    func aNameIsOneVisibleLineWithItsIDLast(_ name: String, _ id: String, _ shown: String) {
        #expect(PlainName.of(name, shortID: id) == shown)
    }

    @Test func aLongNameIsCutAndItsIDIsNot() {
        #expect(PlainName.of(String(repeating: "W", count: 5000), shortID: "e4519b07") == String(repeating: "W", count: 40) + "… (e4519b07)")
        #expect(PlainName.of(String(repeating: "W", count: 39) + " WW") == String(repeating: "W", count: 39) + "…")
    }

    @Test(arguments: ["\u{301}", "\u{93f}", "\u{20dd}", "\u{6d6}"] as [Unicode.Scalar])
    func marksDoNotPileUp(_ mark: Unicode.Scalar) {
        let marks = String(String.UnicodeScalarView(repeatElement(mark, count: 40)))
        #expect(PlainName.of("a\(marks)b").unicodeScalars.count { $0 == mark } == 4)
        #expect(PlainName.of("\(marks)b").unicodeScalars.count { $0 == mark } == 0)
    }
}
