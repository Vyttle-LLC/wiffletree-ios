import Foundation
import Testing
@testable import WiffletreeKit

/// Output below an attach's `to` is a replay: the program that printed it has moved on, so nothing
/// answers it.
@Suite(.timeLimit(.minutes(1)))
struct TerminalReplayTests {
    private let rig = TerminalRig()
    private var host: FakeHost { rig.host }

    private func replayed(_ offset: UInt64, _ text: String) -> TerminalSession.Event {
        .output(TerminalOutput(offset: offset, bytes: TerminalBytes(Data(text.utf8)), isReplay: true))
    }

    private func live(_ offset: UInt64, _ text: String) -> TerminalSession.Event {
        .output(TerminalOutput(offset: offset, bytes: TerminalBytes(Data(text.utf8)), isReplay: false))
    }

    private func next(_ events: inout TerminalRig.Events) async throws -> TerminalOutput {
        while let event = await events.next() {
            if case .output(let output) = event { return output }
        }
        throw ConnectionError.closed
    }

    @Test func whatAnOpenedShellPrintsIsLive() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.printed(Data("hi".utf8), in: session.id)
        #expect(await events.next() == live(0, "hi"))
        #expect(await session.replayEnd == 0)
    }

    @Test func whatWasPrintedBeforeTheAttachIsReplayAndAfterItLive() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.dropConnections(thenPrint: Data("away".utf8), in: session.id)
        await rig.through(.attached, &events)
        #expect(await events.next() == replayed(0, "away"))
        #expect(await session.replayEnd == 4)
        await host.printed(Data("now".utf8), in: session.id)
        #expect(await events.next() == live(4, "now"))
    }

    @Test func aPieceThatStraddlesTheBoundaryComesAsTwo() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.setTerminals { $0.attachTo = 3 }
        await host.dropConnections(thenPrint: Data("oldnew".utf8), in: session.id)
        await rig.through(.attached, &events)
        #expect(await events.next() == replayed(0, "old"))
        #expect(await events.next() == live(3, "new"))
        await session.drew(upTo: 6)
        try await rig.eventually { await host.terminals.acks.last == 6 }
    }

    @Test func withToEqualToFromAllIsLive() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.printed(Data("seen".utf8), in: session.id)
        #expect(try await next(&events).end == 4)
        await session.drew(upTo: 4)
        await host.dropConnections()
        await rig.through(.attached, &events)
        #expect(await session.replayEnd == 4)
        await host.printed(Data("x".utf8), in: session.id)
        #expect(await events.next() == live(4, "x"))
    }

    @Test func aLostRangeLeavesTheBoundaryWhereItIs() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        let flood = Data(repeating: 7, count: FakeTerminals.ringLimit + 100)
        await host.dropConnections(thenPrint: flood, in: session.id)
        let seen = await rig.through(.attached, &events)
        #expect(seen.contains(.lost(100)))
        var last = try await next(&events)
        #expect(last.offset == 100 && last.isReplay)
        while last.end < UInt64(flood.count) {
            last = try await next(&events)
            #expect(last.isReplay)
        }
        await session.drew(upTo: last.end)
        await host.printed(Data("x".utf8), in: session.id)
        #expect(try await !next(&events).isReplay)
    }

    /// Given as live before the drop and not read until after it: by then the program moved on.
    @Test func liveOutputNotReadBeforeAnAttachIsReplayAfterIt() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.printed(Data("ask".utf8), in: session.id)
        _ = try await rig.terminals.status()
        try await rig.eventually { await session.heldUndrawn == 3 }
        await host.dropConnections()
        try await rig.eventually { await session.replayEnd == 3 }
        #expect(try await next(&events) == TerminalOutput(offset: 0, bytes: TerminalBytes(Data("ask".utf8)), isReplay: true))
    }

    // MARK: - Coming back

    @Test func whoeverComesBackIsLetInByTheTokenWhileItLives() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        #expect(await session.isLetIn)
        await session.attachAnew()
        #expect(await !session.isLetIn)
        #expect(await rig.through(.attached, &events) == [.reattaching, .attached])
        #expect(await session.isLetIn)
        #expect(rig.signer.messages.count == 1)
    }

    @Test func onceTheTokenExpiredFaceIDLetsThemInThoughTheLinkNeverDropped() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.setTerminals { $0.now += FakeTerminals.tokenLife + .seconds(1) }
        rig.signer.cancel(true)
        await session.attachAnew()
        await rig.through(.paused(.faceIDNeeded), &events)
        #expect(await !session.isLetIn)
        rig.signer.cancel(false)
        await session.reattach()
        await rig.through(.attached, &events)
        #expect(await session.isLetIn)
    }

    /// A match made for whoever was there before they left lets no one else in.
    @Test func anAttachBegunBeforeTheyCameBackLetsNoOneIn() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.setTerminals { $0.now += FakeTerminals.tokenLife + .seconds(1) }
        let id = session
        rig.signer.whileAsking {
            rig.signer.whileAsking(nil)
            await id.attachAnew()
        }
        await host.dropConnections()
        await rig.through(.attached, &events)
        // That one is given up at once, and another follows.
        #expect(await rig.through(.attached, &events).first == .reattaching)
        #expect(await session.isLetIn)
    }

    @Test func aShellLetGoIsDrivenNoMoreAndGoesOnAtTheHost() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await session.letGo()
        #expect(await events.next() == .ended(.connectionStopped(.closed)))
        #expect(await session.holdsNothing)
        #expect(await host.terminals.sessions[session.id] != nil)
        let next = try rig.terminals.attach(to: session.id, signer: rig.signer, size: rig.size)
        #expect(next !== session)
        var again = next.events.makeAsyncIterator()
        await rig.through(.attached, &again)
    }

    // MARK: - A view that starts over

    /// What made the view fail must not be given to the next one.
    @Test func aViewThatStartsOverIsGivenNothingAgainAndIsAttachedAnew() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.printed(Data("bad".utf8), in: session.id)
        let bad = try await next(&events)
        await host.printed(Data("more".utf8), in: session.id)
        try await rig.eventually { await session.heldUndrawn == 7 }
        await session.startOver()
        let seen = await rig.through(.attached, &events)
        #expect(seen == [.reattaching, .attached])
        #expect(await host.terminals.froms.last == 7)
        #expect(await session.heldUndrawn == 0)
        #expect(await session.replayEnd == 7)
        await session.answer(Data("x".utf8), to: bad)
        await host.printed(Data("new".utf8), in: session.id)
        #expect(await events.next() == live(7, "new"))
        try await session.send(Data("!".utf8))
        try await rig.eventually { await rig.typed(session.id) == Data("!".utf8) }
    }

    @Test func startingOverAfterTheEndDoesNothing() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        try await session.close()
        await rig.through(.ended(.closed(.closed)), &events)
        await session.startOver()
        #expect(await host.terminals.froms.isEmpty)
    }

    // MARK: - Answering

    @Test func liveOutputIsAnsweredAndAReplayNever() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.printed(Data("?".utf8), in: session.id)
        let asked = try await next(&events)
        await session.answer(Data("one".utf8), to: asked)
        try await rig.eventually { await rig.typed(session.id) == Data("one".utf8) }

        await host.dropConnections(thenPrint: Data("?".utf8), in: session.id)
        await rig.through(.attached, &events)
        let replay = try await next(&events)
        #expect(replay.isReplay)
        await session.answer(Data("two".utf8), to: replay)
        // Read as live before the drop, and fed only now.
        await session.answer(Data("three".utf8), to: asked)
        // One the caller marked live itself is told by where it is.
        await session.answer(Data("four".utf8), to: TerminalOutput(offset: 1, bytes: TerminalBytes(Data("?".utf8)), isReplay: false))
        try await session.send(Data("!".utf8))
        try await rig.eventually { await rig.typed(session.id) == Data("one!".utf8) }
    }

    /// Answered while live and still waiting when the link dropped: what asked is below `to` now.
    @Test func anAnswerThatWaitedOverAnAttachIsDroppedAndTypingIsNot() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.printed(Data("?".utf8), in: session.id)
        let asked = try await next(&events)
        await host.setTerminals { $0.inputFaults = [.hold] }
        try await session.send(Data("a".utf8))
        try await rig.eventually { await host.terminals.inputSeqs == [1] }
        try await session.send(Data("b".utf8))
        await session.answer(Data("ANSWER".utf8), to: asked)
        try await session.send(Data("c".utf8))
        await host.dropConnections()
        await rig.through(.attached, &events)
        try await rig.eventually { await rig.typed(session.id) == Data("abc".utf8) }
    }

    @Test func anAnswerIsAPieceOfItsOwn() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.printed(Data("?".utf8), in: session.id)
        let asked = try await next(&events)
        await host.setTerminals { $0.inputFaults = [.full] }
        // Queued one after another while the first waits for room.
        try await session.send(Data("1".utf8))
        try await rig.eventually { await host.terminals.inputSeqs == [1] }
        try await session.send(Data("b".utf8))
        await session.answer(Data("ANSWER".utf8), to: asked)
        try await session.send(Data("c".utf8))
        try await rig.eventually { await rig.typed(session.id) == Data("1bANSWERc".utf8) }
        #expect(await host.terminals.inputs == ["1", "1", "b", "ANSWER", "c"].map { Data($0.utf8) })
    }

    /// On its way when the link dropped, and the host never took it: what asked is below `to` now.
    @Test(arguments: [true, false])
    func aNumberedAnswerTheHostDidNotTakeIsNotResent(faceID: Bool) async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.printed(Data("?".utf8), in: session.id)
        let asked = try await next(&events)
        await session.drew(upTo: 1)
        await host.setTerminals { $0.inputFaults = [.hold] }
        await session.answer(Data("ANSWER".utf8), to: asked)
        try await rig.eventually { await host.terminals.inputSeqs == [1] }
        if faceID { await host.setTerminals { $0.now += .seconds(301) } }
        await host.dropConnections()
        await rig.through(.attached, &events)
        try await session.send(Data("!".utf8))
        try await rig.eventually { await rig.typed(session.id) == Data("!".utf8) }
        // Its number, which the host still expects, goes to what comes next.
        #expect(await host.terminals.inputSeqs == [1, 1])
    }

    @Test func aNumberedAnswerTheHostTookIsNotTypedOver() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.printed(Data("?".utf8), in: session.id)
        let asked = try await next(&events)
        await session.drew(upTo: 1)
        await host.setTerminals { $0.inputFaults = [.dropAfterApplying] }
        await session.answer(Data("ANSWER".utf8), to: asked)
        await rig.through(.attached, &events)
        try await session.send(Data("!".utf8))
        try await rig.eventually { await rig.typed(session.id) == Data("ANSWER!".utf8) }
        #expect(await host.terminals.inputSeqs == [1, 2])
    }

    /// Attaching again on a link that stands, with an answer the host may yet take: its number is
    /// not given away until the host has said.
    @Test(arguments: [true, false])
    func anAnswerInFlightOnALinkThatStandsIsWaitedFor(applies: Bool) async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.printed(Data("?".utf8), in: session.id)
        let asked = try await next(&events)
        let (released, release) = AsyncStream<Void>.makeStream()
        await host.setTerminals { $0.inputFaults = [.late(released, applies: applies)] }
        await session.answer(Data("ANSWER".utf8), to: asked)
        try await rig.eventually { await host.terminals.inputSeqs == [1] }
        await session.replaceAttachment()
        try await Task.sleep(for: .milliseconds(50))
        #expect(await host.commands.count { $0 == "terminal_attach" } == 0)
        release.finish()
        await rig.through(.attached, &events)
        try await session.send(Data("!".utf8))
        try await rig.eventually { await rig.typed(session.id) == Data((applies ? "ANSWER!" : "!").utf8) }
    }

    @Test func aFloodOfQueriesFillsNothing() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.printed(Data("?".utf8), in: session.id)
        let asked = try await next(&events)
        await host.setTerminals { $0.inputFaults = [.hold] }
        try await session.send(Data("a".utf8))
        try await rig.eventually { await host.terminals.inputSeqs == [1] }
        for _ in 0..<3000 { await session.answer(Data(count: 1000), to: asked) }
        #expect(await session.waitingInput <= 1 + TerminalInputQueue.answerLimit)
        // There is room for the person all the same.
        try await session.send(Data(count: 500_000))
    }

    @Test func anEndedSessionAnswersNothing() async throws {
        var (session, events, connection) = try await rig.open()
        defer { connection.close() }
        await host.printed(Data("?".utf8), in: session.id)
        let asked = try await next(&events)
        await host.endTerminal(session.id, reason: "exited", exitStatus: 0)
        await rig.through(.ended(.closed(.exited, exitStatus: 0)), &events)
        await session.answer(Data("x".utf8), to: asked)
        #expect(await session.holdsNothing)
    }

    @Test(arguments: ["\"from\":7,\"to\":6", "\"from\":7", "\"from\":7,\"to\":9007199254740992"])
    func anAttachedAnswerWithNoRightBoundaryIsNotRead(_ fields: String) {
        let json = #"{"attached":{\#(fields),"next_input":1,"resume_token":"\#(Data(count: 32).base64EncodedString())"}}"#
        #expect(throws: (any Error).self) { try HostJSON.decoder.decode(TerminalAttachCommand.Reply.self, from: Data(json.utf8)) }
    }
}
