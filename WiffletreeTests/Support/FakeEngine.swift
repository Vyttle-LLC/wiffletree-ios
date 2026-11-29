import Foundation
import GhosttyTerminal
import Synchronization
@testable import Wiffletree

/// An engine that does what the test says: blocks in a call, fails, or answers.
final class FakeEngine: TerminalEngine {
    struct State {
        var calls: [String] = []
        var fed = Data()
        var onMain = false
        /// Holds every feed until the stream ends.
        var feedGate: AsyncStream<Void>?
        var applyGate: AsyncStream<Void>?
        var fails = false
        /// How much one feed takes.
        var pieces = Int.max
        var replies = Data()
        var outcome = TerminalOutcome.nothing
        var resizeAnswer = Data()
    }

    private let state = Mutex(State())
    private let screen: TerminalFrame

    init(screen: TerminalFrame) { self.screen = screen }

    /// With a frame as an engine makes it, which nothing else can.
    static func make() async throws -> FakeEngine {
        let size = Terminal.Size(columns: 20, rows: 5, cellWidth: 8, cellHeight: 16)
        return FakeEngine(screen: try await GhosttyEngine(size: size).frame())
    }

    var calls: [String] { state.withLock { $0.calls } }
    var fed: Data { state.withLock { $0.fed } }
    var wasOnMain: Bool { state.withLock { $0.onMain } }
    func set(_ change: (inout State) -> Void) { state.withLock { change(&$0) } }

    private func call(_ name: String) throws -> State {
        let onMain = pthread_main_np() != 0
        let now = state.withLock { state in
            state.calls.append(name)
            state.onMain = state.onMain || onMain
            return state
        }
        if now.fails { throw GhosttyTerminal.TerminalError.outOfMemory }
        return now
    }

    func feed(_ output: Data) async throws -> (consumed: Int, replies: Data) {
        let now = try call("feed")
        if let gate = now.feedGate { for await _ in gate {} }
        let taken = output.prefix(now.pieces)
        state.withLock { $0.fed += taken }
        return (taken.count, now.replies)
    }

    func apply(_ request: TerminalRequest) async throws -> TerminalOutcome {
        let now = try call(Self.name(request))
        if let gate = now.applyGate { for await _ in gate {} }
        return now.outcome
    }

    func resize(_ size: Terminal.Size) async throws -> Data {
        try call("resize \(size.columns)x\(size.rows)").resizeAnswer
    }

    func frame() async throws -> TerminalFrame {
        _ = try call("frame")
        return screen
    }

    private static func name(_ request: TerminalRequest) -> String {
        switch request {
        case .key(let key): "key \(key.text)"
        case .scroll(let rows, _, _): "scroll \(rows)"
        case .extendSelection: "extend"
        default: "other"
        }
    }
}
