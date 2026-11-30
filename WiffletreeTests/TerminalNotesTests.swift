import Foundation
import SwiftUI
import Testing
import UIKit
import Vision
@testable import Wiffletree
import WiffletreeKit

/// The Inbox's notes about terminals, in the Mac's words.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(2)))
struct TerminalNotesTests {
    private func snapshot(_ notes: String) throws -> Snapshot {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let json = """
            {"projects": [{"id": "p", "name": "Open"}],
             "sessions": [{"id": "s", "project_id": "p", "name": "Open", "role": "project_orchestrator", "provider": "claude", "status": "ready"}],
             "attention": [{"id": "a", "project_id": "p", "session_id": "s", "operation_id": "question:1", "prompt": "Which?"}],
             "workspace_notes": [\(notes)]}
            """
        return try decoder.decode(Snapshot.self, from: Data(json.utf8))
    }

    private func words(_ kind: String, network: String? = nil, more: Int? = nil) throws -> TerminalNoteWords {
        let note = """
            {"note": "terminal", "id": "n", "device_name": "iPhone\\n\\u202e", "short_id": "e4519b07", "at": 1, "kind": "\(kind)",
             "turned_off_by": "Mac\\u2066Book", "by_short_id": "81c3f09a",
             "network": \(network.map { "\"\($0)\"" } ?? "null"), "more": \(more.map(String.init) ?? "null")}
            """
        return TerminalNoteWords(try #require(snapshot(note).terminalNotes.first), hostName: "Studio Mac")
    }

    @Test func eachKindSaysWhatTheMacSays() throws {
        let opened = try words("opened")
        #expect(opened.title?.hasPrefix("Terminal opened from iPhone (e4519b07) at ") == true)
        #expect(opened.detail == "Not you? Turn it off here, then remove the device on Studio Mac.")
        #expect(try words("turned_off").title == "MacBook (81c3f09a) turned off Terminal for iPhone (e4519b07)")
        let allowed = try words("key_allowed")
        #expect(allowed.title == "Terminal was allowed on iPhone (e4519b07)" && allowed.detail == "It was allowed on Studio Mac.")
        #expect(try words("network_added", network: "10.0.0.0/24").title == "Terminal was allowed from the network 10.0.0.0/24")
        for kind in ["opened", "turned_off", "key_allowed", "network_added"] { #expect(try !words(kind, network: "x").isRed) }
    }

    @Test func whatTheMacDidNotAllowOrCouldNotSaveIsRed() throws {
        let key = try words("not_allowed")
        #expect(key.title == "Something put a Terminal key for iPhone (e4519b07) in Wiffletree’s store")
        #expect(key.detail == "It is not allowed on Studio Mac and does nothing. Look at Remote access there.")
        #expect(try words("not_allowed", network: "10.0.0.0/8\\n\\u202efine").title == "Something put the network 10.0.0.0/8 fine in Wiffletree’s store")
        #expect(try words("not_allowed", more: 12).title == "Something put 12 more keys and networks in Wiffletree’s store")
        #expect(try words("not_allowed", more: 1).title == "Something put 1 more key or network in Wiffletree’s store")
        let taken = try words("not_saved")
        #expect(taken.title == "Taking Terminal away from iPhone (e4519b07) was not saved.")
        #expect(taken.detail == "If it is still allowed, take it away again.")
        let removed = try words("not_saved", network: "10.0.0.0/8")
        #expect(removed.title == "Removing the network 10.0.0.0/8 was not saved.")
        #expect(removed.detail == "If it is still listed, remove it again.")
        #expect(try words("not_recorded", more: 1).title == "1 record about Terminal could not be written")
        #expect(try words("not_recorded", more: 3).title == "3 records about Terminal could not be written")
        for kind in ["not_allowed", "not_saved", "not_recorded"] { #expect(try words(kind).isRed) }
    }

    /// Never an open, nor anything else that may not have happened.
    @Test(arguments: ["", "kind_of_a_later_version", "stopped", "Opened"])
    func aKindItDoesNotKnowSaysNothing(_ kind: String) throws {
        let words = try words(kind)
        #expect(words.title == nil && words.detail == nil && !words.isRed)
    }

    /// In the Inbox's own list, beside a question with long answers, as a row shares out its height.
    @Test(arguments: [CGFloat(375), 390], [DynamicTypeSize.large, .xxLarge, .accessibility5])
    func theInboxShowsItsAnswersAndTheNotesWhole(width: CGFloat, size: DynamicTypeSize) async throws {
        let long = "Survives a power cut, and a nightly copy to the harbour office covers a damaged card, whoever removes it"
        let options = (1...4).map { "\"\($0) \(long)\"" }.joined(separator: ",")
        let kinds = ["opened", "turned_off", "key_allowed", "network_added", "not_allowed", "not_saved", "not_recorded", "later"]
        let notes = kinds.map {
            """
            {"note": "terminal", "id": "\($0)", "device_name": "Michael’s second office iPad upstairs", "short_id": "e4519b07", "at": 1,
             "kind": "\($0)", "turned_off_by": "MacBook Pro", "by_short_id": "81c3f09a", "more": \($0 == "not_recorded" ? "3" : "null"),
             "network": \($0 == "network_added" ? "\"192.168.2.0/24\"" : "null")}
            """
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let json = """
            {"projects": [{"id": "p", "name": "Tide alerts"}],
             "sessions": [{"id": "s", "project_id": "p", "name": "Tide alerts", "role": "project_orchestrator", "provider": "claude", "status": "ready"}],
             "attention": [{"id": "a", "project_id": "p", "session_id": "s", "operation_id": "question:1",
                            "prompt": "\(long). \(long). \(long)?", "options": [\(options)]}],
             "workspace_notes": [\(notes.joined(separator: ","))]}
            """
        let connection = FakeConnection(snapshot: try decoder.decode(Snapshot.self, from: Data(json.utf8)))
        let paired = PairedHost.fake("Studio Mac")
        let terminals = Terminals(keyring: FakeKeyring(), memory: TerminalMemory(UserDefaults(suiteName: "tests.\(UUID())")!), deviceID: { nil })
        _ = terminals.access(to: paired)
        let host = LiveHost(id: .paired(paired.id), paired: paired, lastSeen: nil, connect: { connection })
        connection.yield(.connected(address: HostAddress(host: "192.168.1.20"), level: .control, capabilities: ["terminal"]))
        for _ in 0..<200 where host.snapshot == nil { try await Task.sleep(for: .milliseconds(10)) }

        var layouts: [Text.Layout] = []
        let view = InboxTab(terminals: terminals)
            .modifier(WithHumanMerges(host: host, isInboxOpen: true))
            .environment(host)
            .overlayPreferenceValue(Text.LayoutKey.self) { anchored in
                Color.clear.onChange(of: anchored.map(\.layout), initial: true) { _, latest in layouts = latest }
            }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: 16_000)
        window.rootViewController = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1.5))
        // The question's header, text and four answers; the section's title and foot; each note's
        // header, all but the unknown one's title, four details, and four ways to Terminal access.
        // Then, with no pull request to show, that line and the link to what the list leaves out.
        #expect(layouts.count == 31 + 2)
        #expect(layouts.filter(\.isTruncated).isEmpty)
    }

    /// The cards, then the notes, then the pull requests' part, and all of it while not connected.
    @Test func theNotesStandBetweenTheCardsAndThePullRequests() async throws {
        let note = #"{"note": "terminal", "id": "n", "device_name": "Office iPad", "short_id": "7c1d02ab", "at": 1, "kind": "key_allowed"}"#
        let connection = FakeConnection(snapshot: try snapshot(note))
        let paired = PairedHost.fake("Studio Mac")
        let terminals = Terminals(keyring: FakeKeyring(), memory: TerminalMemory(UserDefaults(suiteName: "tests.\(UUID())")!), deviceID: { nil })
        _ = terminals.access(to: paired)
        let host = LiveHost(id: .paired(paired.id), paired: paired, lastSeen: nil, connect: { connection })
        let rig = try TerminalVouchingTests.Rig()
        rig.show(InboxTab(terminals: terminals).modifier(WithHumanMerges(host: host, isInboxOpen: true)).environment(host))
        await rig.settle()
        // Before a first snapshot nobody knows how many, nor is there any note.
        #expect(try !read(rig).contains("Needs you ·") && !read(rig).contains("Terminal was allowed"))

        connection.yield(.connected(address: HostAddress(host: "192.168.1.20"), level: .control, capabilities: ["terminal"]))
        for _ in 0..<200 where host.snapshot == nil { try await Task.sleep(for: .milliseconds(10)) }
        await rig.settle()
        let connected = try read(rig)
        try expectOrder(
            ["Needs you · 2", "Which?", "Terminal was allowed on Office iPad", "Terminal access", "No pull request to show.", "What this list leaves out"],
            in: connected)
        #expect(!connected.contains("Not connected"))

        connection.yield(.waiting(attempt: 1, error: .closed))
        for _ in 0..<200 where host.isConnected { try await Task.sleep(for: .milliseconds(10)) }
        await rig.settle()
        let away = try read(rig)
        try expectOrder(["Needs you · 2", "Not connected to Studio Mac", "Which?", "Terminal was allowed on Office iPad", "What this list leaves out"], in: away)
        // The notice is the one line that says pull requests aren't checked.
        #expect(!away.contains("not checked") && !away.contains("No pull request to show"))
        #expect(!away.contains("Nothing needs you"))
        #expect(host.inboxCount == 2)
    }

    private func expectOrder(_ words: [String], in text: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        var rest = text[...]
        for word in words {
            let found = try #require(rest.range(of: word), "\(word) in \(text)", sourceLocation: sourceLocation)
            rest = rest[found.upperBound...]
        }
    }

    /// What the window's pixels read, from top to bottom.
    private func read(_ rig: TerminalVouchingTests.Rig) throws -> String {
        let image = UIGraphicsImageRenderer(bounds: rig.window.bounds).image { _ in
            rig.window.drawHierarchy(in: rig.window.bounds, afterScreenUpdates: true)
        }
        let request = VNRecognizeTextRequest()
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: try #require(image.cgImage)).perform([request])
        return (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            .compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n").replacing("•", with: "·")
    }

    /// The cards scroll under it, and nothing of them shows through.
    @Test(arguments: [UIUserInterfaceStyle.light, .dark])
    func thePinnedHeaderIsOnTheListsGround(_ style: UIUserInterfaceStyle) async throws {
        let note = #"{"note": "terminal", "id": "n", "device_name": "Office iPad", "short_id": "7c1d02ab", "at": 1, "kind": "not_allowed"}"#
        let connection = FakeConnection(snapshot: try snapshot(Array(repeating: note, count: 12).joined(separator: ",")))
        let host = LiveHost(id: .paired(DeviceKey().id), paired: .fake("Studio Mac"), lastSeen: nil, connect: { connection })
        connection.yield(.connected(address: HostAddress(host: "192.168.1.20"), level: .control))
        for _ in 0..<200 where host.snapshot == nil { try await Task.sleep(for: .milliseconds(10)) }
        let terminals = Terminals(keyring: FakeKeyring(), memory: TerminalMemory(UserDefaults(suiteName: "tests.\(UUID())")!), deviceID: { nil })
        let rig = try TerminalVouchingTests.Rig()
        rig.window.overrideUserInterfaceStyle = style
        rig.show(InboxTab(terminals: terminals).modifier(WithHumanMerges(host: host, isInboxOpen: true)).environment(host))
        await rig.settle()
        func list(_ view: UIView) -> UICollectionView? { view as? UICollectionView ?? view.subviews.lazy.compactMap(list).first }
        let scroll = try #require(list(rig.window))
        for offset in [420.0, 455, 500] {
            scroll.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
            await rig.settle()
            let header = try #require(scroll.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader).last)
            let band = header.convert(header.bounds, to: rig.window)
            let pixels = rig.pixels()
            let ground: [Int] = style == .light ? [0xF3, 0xF2, 0xED] : [0x1A, 0x26, 0x2D]
            var other = 0
            // Right of its word, where only a card could be.
            for y in Int(band.minY) + 1..<Int(band.maxY) - 1 {
                for x in 160..<370 {
                    let at = (y * 390 + x) * 4
                    if (0..<3).contains(where: { abs(Int(pixels[at + $0]) - ground[$0]) > 3 }) { other += 1 }
                }
            }
            #expect(other == 0, "\(other) at offset \(offset), in \(band)")
        }
    }

    @Test func theBadgeCountsEachNoteAndItemOnce() async throws {
        let notes = #"{"note": "terminal", "id": "n1", "device_name": "x", "at": 1, "kind": "opened"}, {"note": "terminal", "id": "n2", "device_name": "x", "at": 1}, {"note": "device_paired", "device_id": "x"}"#
        let connection = FakeConnection(snapshot: try snapshot(notes))
        let host = LiveHost(id: .paired(DeviceKey().id), paired: .fake("Studio Mac"), lastSeen: nil, connect: { connection })
        connection.yield(.connected(address: HostAddress(host: "192.168.1.20"), level: .control))
        for _ in 0..<200 where host.snapshot == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(host.openAttentionCount == 1 && host.inboxCount == 3)
        // The host's own count is of the same things, and adds none.
        connection.yield(.attention(count: 3))
        try await Task.sleep(for: .milliseconds(50))
        #expect(host.inboxCount == 3)
        let model = InboxModel(host: host)
        #expect(model.open.count + model.terminalNotes.count == host.inboxCount)
    }
}
